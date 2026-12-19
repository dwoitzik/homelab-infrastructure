# ollama

Ollama LLM server on the AI LXC, CPU-only, with the models its clients use pulled
and pinned to the LXC's thread count. Clients named in the defaults: paperless-gpt
(text and vision), Open WebUI, Vane.

## Hosts

`ai_nodes` (ct-srv-ai-01), after `common` and `node_exporter_native` in the same
play.

```sh
cd ansible && ansible-playbook site.yml --limit ai_nodes --tags ollama --check --diff  # dry run first
cd ansible && ansible-playbook site.yml --limit ai_nodes --tags ollama
```

## What it does

- Installs `curl` and `zstd`; runs the upstream `https://ollama.com/install.sh`
  only when `/usr/local/bin/ollama` is missing, so later runs do not upgrade Ollama.
- Adds the `ollama` user to `video` and `render`.
- `/etc/systemd/system/ollama.service.d/override.conf` sets
  `OLLAMA_HOST=0.0.0.0` (listens on all interfaces, default port 11434). No GPU
  variables: the iGPU paths crashed under sustained load, see the comment in
  `tasks/main.yml` before re-enabling one.
- Enables and starts `ollama`.
- Pulls each model in `ollama_models` that `ollama list` does not show yet.
- Re-creates each model under the same tag with `PARAMETER num_thread
  <ollama_num_thread>` when its parameters do not already contain that value, so
  every client gets the thread count without passing options.

## Variables

| Variable            | Default                                   |
| ------------------- | ----------------------------------------- |
| `ollama_models`     | `qwen2.5:7b-instruct`, `minicpm-v:latest` |
| `ollama_num_thread` | `4` (must match the LXC's core count)     |

## Verify

```sh
systemctl status ollama
ollama list
ollama show qwen2.5:7b-instruct --parameters   # num_thread 4
curl -s http://localhost:11434/api/tags
```

## State

Models are re-downloadable; the role pulls anything missing on the next run.
