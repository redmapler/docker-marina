# docker-marina

English | [简体中文](README.zh-CN.md)

*A Docker Compose dock where your local dev services are moored.*

Docker environment for local development on Windows: run MySQL, Redis and other services as shared, always-on containers so you don't recreate them for every project — plus Portainer CE as a web UI to manage the containers.

## Quick Start

Prerequisites: Docker Desktop (Windows) with Docker Compose v2 ≥ 2.20 (`compose.yml` uses `include`).

**Option A: one-shot script** (Git Bash / WSL) — reads `script/config.yaml`, creates the network and DBHub config, then starts only the listed services:

```bash
bash script/start.sh          # starts only the services in the config file
```

The example is in `script/config.example.yaml`. On the first run, the script creates an empty `script/config.yaml` if it does not exist. Edit `script/config.yaml`, for example:

```yaml
services:
  - mysql
  - redis
  - dbhub
  - kibana  # also starts elasticsearch through depends_on
```

Use Compose service names, not filenames. Compose starts declared `depends_on` dependencies automatically. The script does not stop existing containers. It waits for Portainer and prints its setup token only when `portainer` is configured. `--no-start` still performs preparation only.

> Invoked from PowerShell, `bash` is WSL's: keep the forward slashes (`bash script/start.sh`) and enable Docker Desktop's WSL integration for your distro.

**Option B: manual steps** (PowerShell)

```powershell
# 1. Create the external network (skipped if it exists; dev_net is declared external in compose)
docker network create dev_net

# 2. Prepare the DBHub config BEFORE starting: dbhub.yml bind-mounts dbhub.toml, and if the
#    file is missing Docker creates an empty directory in its place and the container fails
copy conf\dbhub\dbhub.example.toml conf\dbhub\dbhub.toml

# 3. Start the default services (mysql / redis / dbhub / portainer); pulls images on first run
docker compose up -d

# 4. Get the Portainer setup token (printed in the container log on every start)
docker compose logs portainer
```

Open <http://localhost:19000>, paste the `setup_token` from the log and create the admin user — within 5 minutes of the container starting. If the instance locks, `docker compose restart portainer` prints a fresh token.

> `dev_net` is declared `external` in `compose.yml`, so it must exist before Compose starts. The startup script creates it if needed and Docker assigns the subnet automatically. An existing `dev_net` is reused unchanged.

## Service List

| Service | Container | Image | Host port | Started by plain `docker compose up -d` |
| --- | --- | --- | --- | --- |
| `mysql` | `common-mysql` | `mysql:8.0` | 13306 → 3306 | Yes (required) |
| `redis` | `common-redis` | `redis:7.0.4` | 16379 → 6379 | Yes |
| `dbhub` | `common-dbhub` | `bytebase/dbhub:latest` | 18080 → 8080 | Yes |
| `portainer` | `common-portainer` | `portainer/portainer-ce:lts` | 19000 → 9000 | Yes |
| `nginx` | `common-nginx` | `nginx:1.24.0` | 80 / 443 | No |
| `elasticsearch` | `common-elasticsearch` | `elasticsearch:8.11.0` | 19200 / 19300 | Yes |
| `kibana` | `common-kibana` | `kibana:8.11.0` | 15601 → 5601 | Yes |
| `qdrant` | `qdrant` | `qdrant/qdrant:latest` | 6333 / 6334 | No |
| `milvus` | `common-milvus` | `milvusdb/milvus:v2.4.15` | 19530 → 9091 | No |
| `n8n` | `common-n8n` | `docker.n8n.io/n8nio/n8n` | 15678 → 5678 | No |
| `unsloth` | `common-unsloth` | `unsloth/unsloth:latest` | 8000 / 8888 | No (GPU) |
| `unsloth-rocm` | `common-unsloth-rocm` | `unsloth/unsloth-rocm:latest` | 8000 / 8888 | No (GPU) |

Services marked "No" carry `profiles: ["optional"]`. The startup script still starts only services listed in `script/config.yaml`. For manual Compose startup, enable them via `docker compose --profile optional up -d <service>`.

## Portainer

- URL: <http://localhost:19000> (LAN: `http://<host-IP>:19000`)
- **First visit**: the setup screen asks for a *setup token*, printed in the container log on every start (`docker compose logs portainer`, line `setup_token=...`). Paste it, then create the admin user within 5 minutes of the container starting; if the instance locks, `docker compose restart portainer` prints a fresh token
- The token prevents someone else on the LAN from creating the admin account first. For a trusted network you can disable it with `command: ["--no-setup-token"]` in `services/portainer.yml`
- Portainer talks to the Docker engine through `/var/run/docker.sock`; its own data is stored in `./data/portainer`
- Stacks started from the CLI (`docker compose up`) appear as "Limited" in Portainer — you can still start/stop containers, view logs and open a console

## MySQL / Redis

| Service | Address | User | Password |
| --- | --- | --- | --- |
| MySQL | `localhost:13306` | `root` | `123456` |
| Redis | `localhost:16379` | — | `dev123456` |

When connecting other projects as containers, set networks to `dev_net` and use the host gateway address (inside containers, `host.docker.internal` also works):

```bash
docker network inspect dev_net --format '{{range .IPAM.Config}}{{println .Gateway}}{{end}}'

mysql -h 127.0.0.1 -P 13306 -uroot -p123456
redis-cli -h 127.0.0.1 -p 16379 -a dev123456
```

## DBHub Database MCP Server

Runs as a resident container (HTTP transport) for MCP clients such as Trae / Codex — no local Node.js environment needed.

- Container `common-dbhub`, image `bytebase/dbhub`
- MCP endpoint: `http://localhost:18080/mcp` (listens on all interfaces; LAN: `http://<host-IP>:18080/mcp`; **no authentication** — make sure your network is trusted)
- Health check: `http://localhost:18080/healthz`
- Config: `conf/dbhub/dbhub.toml` (contains real credentials, ignored by .gitignore), template in `dbhub.example.toml`; changes **hot-reload**, no restart needed

Configured data sources (multi-source mode; tool names are `execute_sql_<source_id>` / `search_objects_<source_id>`, hyphens become underscores):

| Source id | Description |
| --- | --- |
| `local` | Local MySQL (`common-mysql`, via `host.docker.internal:13306` inside the container) |
| `test-tree` | Remote test server (Treecenter) |
| `prod-tree` | Remote production server (Treecenter) |
| `likeprompt` | Prompt-sharing database |
| `answer` | In-class Q&A assistant (Zhuayin Planet) |
| `safe` | Alliance training system (production) |
| `cs_agent`, `mcp-services`, `evaldesk` | Remote sources, `lazy = true` |

The `local` source resolves `host.docker.internal` through the `extra_hosts` entry in `services/dbhub.yml` (`host-gateway`) — required on native Linux Docker, where the name does not exist by default.

`search_objects_*` is read-only (inspect schemas), `execute_sql_*` runs SQL; remote sources are `lazy = true`, so startup won't force a connection and exit when unreachable.

Client config:

Trae (`mcp.json`):

```json
{ "mcpServers": { "dbhub": { "url": "http://localhost:18080/mcp" } } }
```

Codex CLI (`~/.codex/config.toml`):

```toml
[mcp_servers.dbhub]
url = "http://localhost:18080/mcp"
startup_timeout_sec = 20
tool_timeout_sec = 120   # first queries against remote sources like Doris can be slow
```

Ops commands:

```bash
docker logs -f common-dbhub
docker inspect --format '{{.State.Health.Status}}' common-dbhub
docker compose up -d dbhub
```

## Elasticsearch / Kibana

- ES: `http://localhost:19200`, user `elastic`, password `dev123456`
- Kibana: `http://localhost:15601`, same credentials (UI set to Chinese)

```bash
curl -u elastic:dev123456 http://localhost:19200/_cluster/health?pretty

curl -u elastic:dev123456 -X PUT http://localhost:19200/my_index \
  -H "Content-Type: application/json" \
  -d '{"settings":{"number_of_shards":1,"number_of_replicas":0}}'

curl -u elastic:dev123456 -X POST http://localhost:19200/my_index/_doc/1 \
  -H "Content-Type: application/json" \
  -d '{"title":"Hello Elasticsearch","content":"First document"}'

curl -u elastic:dev123456 "http://localhost:19200/my_index/_search?pretty" \
  -H "Content-Type: application/json" \
  -d '{"query":{"match":{"title":"Hello"}}}'
```

You can also run DSL queries directly in Kibana Dev Tools.

## Vector Databases

**Qdrant**: REST `http://localhost:6333`, gRPC 6334, web console <http://localhost:6333/dashboard>, data in `./data/qdrant_storage`.

**Milvus** (standalone mode): host port `19530` maps to container `9091` (HTTP/health check), data in `./data/milvus`.

```bash
curl http://localhost:19530/health
```

```python
# pip install pymilvus
import random
from pymilvus import connections, Collection, CollectionSchema, FieldSchema, DataType

connections.connect(host="localhost", port="19530")

fields = [
    FieldSchema(name="id", dtype=DataType.INT64, is_primary=True, auto_id=True),
    FieldSchema(name="embedding", dtype=DataType.FLOAT_VECTOR, dim=128),
    FieldSchema(name="content", dtype=DataType.VARCHAR, max_length=500),
]
collection = Collection(name="my_vectors", schema=CollectionSchema(fields))

vectors = [[random.random() for _ in range(128)] for _ in range(10)]
collection.insert([vectors, [f"content {i}" for i in range(10)]])
collection.flush()

results = collection.search(
    data=vectors[0:1], anns_field="embedding",
    param={"metric_type": "L2", "params": {"nprobe": 10}},
    limit=5, output_fields=["content"],
)
print(results)
```

## n8n Workflow Automation

Visit <http://localhost:15678>; the timezone is set to `Asia/Shanghai` and data lives in `./data/n8n`.

## Unsloth LLM Fine-tuning (GPU machines only)

> Official docs: <https://unsloth.ai/docs/get-started/install/docker>

Two variants share the same data directories and ports — start only the one matching your GPU. Both carry `profiles: ["optional"]` and never start by default.

| Service | GPU | Image | Host requirements |
| --- | --- | --- | --- |
| `unsloth` | NVIDIA | `unsloth/unsloth:latest` | NVIDIA driver + nvidia-container-toolkit |
| `unsloth-rocm` | AMD (ROCm) | `unsloth/unsloth-rocm:latest` | `/dev/kfd` + `/dev/dri` nodes, `video`/`render` groups |

```bash
docker compose --profile optional up -d unsloth        # NVIDIA
docker compose --profile optional up -d unsloth-rocm   # AMD
```

- Web UI / API: <http://localhost:8000> — JupyterLab: <http://localhost:8888> (password from `JUPYTER_PASSWORD` in `services/unsloth*.yml`, replace the `change-me` placeholder)
- Workspace: `./data/unsloth/workspace` (mounted at `/workspace/host`) — HuggingFace cache: `~/.cache/huggingface` — Studio assets: `./data/unsloth/unsloth-studio`
- The image is several GB; the first `up` takes a while to pull. Both services bind the same host ports, so never run both on the same machine at once

## Directory Layout

```
compose.yml           single entry: networks + include list only
services/*.yml        one file per service, independently maintainable
script/               start.sh one-click bootstrap
conf/                 per-service config files
data/                 per-service data and logs (mounted dirs)
```

`include` entries must explicitly set `project_directory: .`, otherwise relative paths like `./data` inside included files resolve against `services/` and mounts end up in the wrong place.

## Common Commands

```bash
docker compose up -d                                  # start default services
docker compose ps                                     # check status
docker compose logs -f --tail=100 <service>           # view logs
docker compose --profile optional up -d <service>     # start an optional service
docker compose stop <service>                         # stop a single service
docker compose down                                   # stop and remove all containers (data kept)
```
