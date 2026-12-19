# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183

# Sorts the Immich library into albums (trips, memes, documents); see
# kubernetes/apps/immich/README.md.
FROM python:3.14-slim@sha256:f184ac0582d6fbb935f7398493e0e2dc0a378afb0ee0ce9fe9cf42529e419f76

ARG ORGANIZER_VERSION=1.0.0

COPY requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir -r /app/requirements.txt
COPY organizer.py /app/organizer.py

USER 65534:65534
ENTRYPOINT ["python", "/app/organizer.py"]
