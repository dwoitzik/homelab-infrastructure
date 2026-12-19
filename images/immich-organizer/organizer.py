"""Sorts one Immich user's library into albums: trips, memes, documents.

Reads the Immich database read-only (CLIP embeddings, OCR text, EXIF) and
changes the library only through the Immich API: it creates albums and adds
assets to them. It never removes, deletes, archives or moves anything.

An asset that was added to an album once is remembered in a ConfigMap, so an
asset the user takes out of an album is not added back on the next run.
"""

import base64
import gzip
import json
import math
import os
import ssl
import sys
import urllib.error
import urllib.request
import uuid
from collections import Counter
from datetime import timedelta

import psycopg

API = os.environ.get("IMMICH_API", "http://immich-server:2283/api")
ML = os.environ.get("IMMICH_ML", "http://immich-ml:3003")
API_KEY = os.environ["IMMICH_API_KEY"]
DRY_RUN = os.environ.get("DRY_RUN", "false").lower() == "true"
STATE_CM = os.environ.get("STATE_CONFIGMAP", "immich-organizer-state")
NAMESPACE = os.environ.get("POD_NAMESPACE", "apps")

ALBUM_DESCRIPTION = "Automatically sorted by immich-organizer."
MEME_ALBUM = os.environ.get("MEME_ALBUM", "Memes")
DOCUMENT_ALBUM = os.environ.get("DOCUMENT_ALBUM", "Dokumente & Belege")

# Trips: days with geotagged photos at least TRIP_MIN_KM from home.
TRIP_MIN_KM = float(os.environ.get("TRIP_MIN_KM", "100"))
TRIP_MAX_GAP_DAYS = int(os.environ.get("TRIP_MAX_GAP_DAYS", "3"))
TRIP_SAME_COUNTRY_GAP_DAYS = int(os.environ.get("TRIP_SAME_COUNTRY_GAP_DAYS", "7"))
TRIP_MIN_PHOTOS = int(os.environ.get("TRIP_MIN_PHOTOS", "10"))
DAYTRIP_MIN_PHOTOS = int(os.environ.get("DAYTRIP_MIN_PHOTOS", "15"))

# Zero-shot classes for CLIP. An asset counts as a meme or document only if
# that class beats every other class, including the "everything else" ones.
CLASSES = {
    "meme": [
        "an internet meme with a funny text caption",
        "a meme image with bold white impact font text",
        "a funny reaction image with a caption",
        "a cartoon or comic with a joke",
    ],
    "document": [
        "a photo of a handwritten note on paper",
        "a photo of a printed document or letter",
        "a photo of a receipt or invoice",
        "a photo of a whiteboard or blackboard with writing",
        "a scanned form or contract",
    ],
    "people": [
        "a photo of children playing",
        "a family photo",
        "a photo of friends together",
        "a selfie",
        "a portrait photo of a person",
    ],
    "place": [
        "a landscape photo",
        "a beach or sea",
        "a city street or building",
        "a concert or party",
        "a photo of a room",
        "a supermarket or store shelf",
        "a shopping mall",
    ],
    "thing": [
        "a photo of a car",
        "a photo of food",
        "a photo of a pet",
        "a product photo",
        "a screenshot of a shopping app or website",
        "a screenshot of a chat conversation",
    ],
    "screen": [
        "a photo of a laptop or computer screen",
        "a photo of a TV screen",
        "a photo of a projector presentation in a lecture hall",
        "a photo of a calculator display",
    ],
}
MARGIN = float(os.environ.get("CLASS_MARGIN", "0.01"))
MEME_MIN_OCR = int(os.environ.get("MEME_MIN_OCR_CHARS", "15"))
DOCUMENT_MIN_OCR = int(os.environ.get("DOCUMENT_MIN_OCR_CHARS", "40"))


def log(msg):
    print(msg, flush=True)


def http(method, url, body=None, headers=None, ctx=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers=headers or {})
    if data is not None:
        req.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(req, timeout=120, context=ctx) as r:
        raw = r.read()
        return json.loads(raw) if raw else None


def api(method, path, body=None):
    return http(method, API + path, body, {"x-api-key": API_KEY, "Accept": "application/json"})


# --- state in a ConfigMap ------------------------------------------------

K8S = "https://kubernetes.default.svc"
SA = "/var/run/secrets/kubernetes.io/serviceaccount"


def k8s(method, path, body=None):
    token = open(f"{SA}/token").read()
    ctx = ssl.create_default_context(cafile=f"{SA}/ca.crt")
    headers = {"Authorization": f"Bearer {token}"}
    if method == "PATCH":
        headers["Content-Type"] = "application/merge-patch+json"
        req = urllib.request.Request(K8S + path, data=json.dumps(body).encode(), method=method, headers=headers)
        with urllib.request.urlopen(req, timeout=30, context=ctx) as r:
            return json.loads(r.read())
    return http(method, K8S + path, body, headers, ctx)


def load_state():
    if not os.path.exists(f"{SA}/token"):
        return {}
    try:
        cm = k8s("GET", f"/api/v1/namespaces/{NAMESPACE}/configmaps/{STATE_CM}")
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return {}
        raise
    blob = (cm.get("binaryData") or {}).get("state.json.gz")
    return json.loads(gzip.decompress(base64.b64decode(blob))) if blob else {}


def save_state(state):
    blob = base64.b64encode(gzip.compress(json.dumps(state, sort_keys=True).encode())).decode()
    body = {"binaryData": {"state.json.gz": blob}}
    try:
        k8s("PATCH", f"/api/v1/namespaces/{NAMESPACE}/configmaps/{STATE_CM}", body)
    except urllib.error.HTTPError as e:
        if e.code != 404:
            raise
        body["metadata"] = {"name": STATE_CM}
        k8s("POST", f"/api/v1/namespaces/{NAMESPACE}/configmaps", body)


# --- CLIP ------------------------------------------------------------------

def text_embedding(model, text):
    boundary = uuid.uuid4().hex
    parts = [
        ("entries", json.dumps({"clip": {"textual": {"modelName": model}}})),
        ("text", text),
    ]
    body = b"".join(
        f'--{boundary}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode() for k, v in parts
    ) + f"--{boundary}--\r\n".encode()
    req = urllib.request.Request(
        ML + "/predict", data=body, method="POST",
        headers={"Content-Type": f"multipart/form-data; boundary={boundary}"},
    )
    with urllib.request.urlopen(req, timeout=120) as r:
        vec = json.loads(r.read())["clip"]
    return json.loads(vec) if isinstance(vec, str) else vec


def class_vectors(model):
    out = {}
    for name, prompts in CLASSES.items():
        vecs = [text_embedding(model, p) for p in prompts]
        mean = [sum(x) / len(x) for x in zip(*vecs)]
        norm = math.sqrt(sum(x * x for x in mean))
        out[name] = [x / norm for x in mean]
    return out


# --- queries ---------------------------------------------------------------

OWN_VISIBLE = """a."ownerId" = %(owner)s and a."deletedAt" is null and a.visibility = 'timeline'"""


def classify(cur, vectors):
    names = list(vectors)
    sims = ", ".join(f"1 - (s.embedding <=> %({n})s::vector) as {n}" for n in names)
    params = {n: str(v) for n, v in vectors.items()}
    params["owner"] = OWNER
    cur.execute("set local enable_indexscan = off")
    cur.execute("set local enable_bitmapscan = off")
    cur.execute(
        f"""select a.id::text, e.make,
                   coalesce((select sum(length(o.text)) from asset_ocr o where o."assetId" = a.id), 0),
                   {sims}
            from smart_search s
            join asset a on a.id = s."assetId"
            left join asset_exif e on e."assetId" = a.id
            where {OWN_VISIBLE} and a.type = 'IMAGE'""",
        params,
    )
    memes, documents = [], []
    for row in cur.fetchall():
        asset_id, make, ocr = row[0], row[1], row[2]
        score = dict(zip(names, row[3:]))
        best = max(score, key=score.get)
        margin = score[best] - max(v for k, v in score.items() if k != best)
        if margin <= MARGIN:
            continue
        if best == "meme" and make is None and ocr >= MEME_MIN_OCR:
            memes.append(asset_id)
        elif best == "document" and ocr >= DOCUMENT_MIN_OCR:
            documents.append(asset_id)
    return memes, documents


def home_location(cur):
    """Median position of the city with the most geotagged photos."""
    cur.execute(
        f"""select e.city from asset a join asset_exif e on e."assetId" = a.id
            where {OWN_VISIBLE} and e.city is not null
            group by e.city order by count(*) desc limit 1""",
        {"owner": OWNER},
    )
    row = cur.fetchone()
    if not row:
        return None
    cur.execute(
        f"""select percentile_cont(0.5) within group (order by e.latitude),
                   percentile_cont(0.5) within group (order by e.longitude)
            from asset a join asset_exif e on e."assetId" = a.id
            where {OWN_VISIBLE} and e.city = %(city)s and e.latitude is not null""",
        {"owner": OWNER, "city": row[0]},
    )
    return cur.fetchone()


def trips(cur, home):
    cur.execute(
        f"""select a."localDateTime"::date, e.city, e.country,
                   6371 * 2 * asin(sqrt(power(sin(radians(e.latitude - %(lat)s) / 2), 2)
                     + cos(radians(%(lat)s)) * cos(radians(e.latitude))
                     * power(sin(radians(e.longitude - %(lon)s) / 2), 2)))
            from asset a join asset_exif e on e."assetId" = a.id
            where {OWN_VISIBLE} and e.latitude is not null""",
        {"owner": OWNER, "lat": home[0], "lon": home[1]},
    )
    days = {}
    for d, city, country, km in cur.fetchall():
        if km < TRIP_MIN_KM:
            continue
        day = days.setdefault(d, {"cities": Counter(), "countries": Counter(), "n": 0})
        day["n"] += 1
        if city:
            day["cities"][city] += 1
        if country:
            day["countries"][country] += 1

    groups = []
    for d in sorted(days):
        country = days[d]["countries"].most_common(1)[0][0] if days[d]["countries"] else None
        if groups:
            last = groups[-1]
            gap = (d - last["end"]).days
            if gap <= TRIP_MAX_GAP_DAYS or (gap <= TRIP_SAME_COUNTRY_GAP_DAYS and country == last["country"]):
                last["end"] = d
                last["days"].append(d)
                continue
        groups.append({"start": d, "end": d, "days": [d], "country": country})

    result = []
    for g in groups:
        n = sum(days[d]["n"] for d in g["days"])
        cities = Counter()
        for d in g["days"]:
            cities.update(days[d]["cities"])
        place = cities.most_common(1)[0][0] if cities else (g["country"] or "Unterwegs")
        length = (g["end"] - g["start"]).days + 1
        if length >= 2 and n >= TRIP_MIN_PHOTOS:
            name = f"Urlaub {place} {g['start']:%m/%Y}"
        elif length == 1 and n >= DAYTRIP_MIN_PHOTOS:
            name = f"Ausflug {place} {g['start']:%d.%m.%Y}"
        else:
            continue
        result.append((name, g["start"], g["end"]))
    return result


def trip_assets(cur, start, end):
    """Own camera photos and videos of the trip days; no screenshots or forwarded images."""
    cur.execute(
        f"""select a.id::text from asset a left join asset_exif e on e."assetId" = a.id
            where {OWN_VISIBLE}
              and a."localDateTime" >= %(start)s and a."localDateTime" < %(end)s
              and (e.make is not null or e.latitude is not null)
              and a."originalFileName" !~* '^screenshot'""",
        {"owner": OWNER, "start": start, "end": end + timedelta(days=1)},
    )
    return [r[0] for r in cur.fetchall()]


# --- albums ----------------------------------------------------------------

def ensure_album(albums, name):
    if name in albums:
        return albums[name]
    if DRY_RUN:
        log(f"dry-run: would create album {name!r}")
        return None
    album = api("POST", "/albums", {"albumName": name, "description": ALBUM_DESCRIPTION})
    albums[name] = album["id"]
    log(f"created album {name!r}")
    return album["id"]


def add_to_album(albums, state, name, asset_ids):
    done = set(state.get(name, []))
    new = [a for a in asset_ids if a not in done]
    if not new:
        return 0
    album_id = ensure_album(albums, name)
    if DRY_RUN:
        log(f"dry-run: would add {len(new)} assets to {name!r}")
        return len(new)
    for i in range(0, len(new), 500):
        api("PUT", f"/albums/{album_id}/assets", {"ids": new[i:i + 500]})
    state[name] = sorted(done | set(new))
    log(f"added {len(new)} assets to {name!r}")
    return len(new)


def main():
    global OWNER
    me = api("GET", "/users/me")
    OWNER = me["id"]
    albums = {a["albumName"]: a["id"] for a in api("GET", "/albums")}
    state = load_state()

    dsn = (
        f"host={os.environ.get('DB_HOST', 'immich-postgres')} dbname={os.environ.get('DB_NAME', 'immich')} "
        f"user={os.environ.get('DB_USER', 'immich')} password={os.environ['DB_PASSWORD']} "
        "options='-c default_transaction_read_only=on' application_name=immich-organizer"
    )
    with psycopg.connect(dsn) as conn, conn.cursor() as cur:
        cur.execute("select value -> 'machineLearning' -> 'clip' ->> 'modelName' from system_metadata where key = 'system-config'")
        row = cur.fetchone()
        model = (row and row[0]) or "ViT-B-32__openai"

        added = 0
        memes, documents = classify(cur, class_vectors(model))
        log(f"classified: {len(memes)} memes, {len(documents)} documents")
        added += add_to_album(albums, state, MEME_ALBUM, memes)
        added += add_to_album(albums, state, DOCUMENT_ALBUM, documents)

        home = home_location(cur)
        if home is None:
            log("no geotagged photos, skipping trips")
        else:
            for name, start, end in trips(cur, home):
                added += add_to_album(albums, state, name, trip_assets(cur, start, end))

    if not DRY_RUN:
        save_state(state)
    log(f"done, {added} assets added")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:  # noqa: BLE001
        log(f"failed: {e!r}")
        sys.exit(1)
