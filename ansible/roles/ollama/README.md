# ollama

Ollama LLM server on the AI LXC, CPU-only. Clients: SearXNG (AI answer above the
results), paperless-gpt (titles) and Open WebUI. SearXNG and paperless-gpt use the
alias `homelab-chat`, never a concrete model.

## Hosts

`ai_nodes` (ct-srv-ai-01), after `common` and `node_exporter_native` in the same
play.

```sh
cd ansible && ansible-playbook site.yml --limit ai_nodes --tags ollama --check --diff  # dry run first
cd ansible && ansible-playbook site.yml --limit ai_nodes --tags ollama
```

## What it does

- Installs Ollama with the upstream script when it is missing, and the systemd
  override: all interfaces, two parallel requests, one model that stays loaded. No GPU: see the comment in `tasks/main.yml`.
- Creates the alias `homelab-chat` from `ollama_initial_model` when it does not
  exist. An existing alias is left alone, because the timer may have moved it.
- Removes `ollama_absent_models`.
- `ollama-preload.service` loads the model after every start of Ollama.
- Installs `/usr/local/sbin/ollama-maintain` and its monthly timer.

## Automatic updates

`ollama-maintain.timer` runs on the 8th of each month at 10:00:

1. **Ollama:** installs the newest release that is at least 7 days old, after
   checking its SHA-256. If the model then answers worse or over 30% slower, the
   old version is restored and the unit fails, which raises `SystemdUnitFailed`.
2. **Model:** reads the newest models from the Ollama library, skips special-purpose
   ones and anything over `ollama_max_model_gb`, and runs up to four new ones
   through 14 fixed tests (search answers with sources, document title, sender,
   date, type, a prompt injection). The alias moves only if a model is at least 20%
   faster at equal score, or two tests better at about the same speed.

A model is tested once; results are in `/var/lib/ollama-model-select/state.json`.

```sh
ollama-maintain eval homelab-chat               # score the current model
journalctl -u ollama-maintain                   # what the last run did
ollama cp homelab-chat:previous homelab-chat    # go back to the previous model
```

## Variables

| Variable                   | Default                | Meaning                                |
| -------------------------- | ---------------------- | -------------------------------------- |
| `ollama_alias`             | `homelab-chat`         | Name the clients use                   |
| `ollama_initial_model`     | `gemma4:e2b-it-qat`    | Model behind the alias on a fresh host |
| `ollama_absent_models`     | earlier models         | Removed when present                   |
| `ollama_num_thread`        | `4`                    | Must match the LXC's core count        |
| `ollama_num_ctx`           | `8192`                 | Context size set in the alias          |
| `ollama_max_model_gb`      | `5.5`                  | Largest model the timer tries          |
| `ollama_maintain_schedule` | 8th of the month 10:00 | systemd calendar expression            |

## State

Models are re-downloadable. After a rebuild the role starts from
`ollama_initial_model` and the timer picks again.
