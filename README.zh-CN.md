# docker-marina

[English](README.md) | 简体中文

*本地开发服务停靠的码头——一套 Compose 跑起 MySQL / Redis / ES / Milvus 等常用中间件。*

Windows 本地开发用 Docker 环境：把 MySQL、Redis 等服务做成多项目共用的常驻容器，避免每个项目重复创建；同时内置 Portainer CE 作为 Web 管理界面，用于查看与启停容器。

## 快速开始

前置条件：Docker Desktop（Windows）且 Docker Compose v2 ≥ 2.20（`compose.yml` 使用了 `include` 语法）。

**方式一：一键脚本**（Git Bash / WSL）——读取 `script/config.yaml`，自动创建网络、生成 DBHub 配置，并只启动配置文件中列出的服务：

```bash
bash script/start.sh          # 只启动配置文件中的服务
```

示例配置见 `script/config.example.yaml`。首次运行时，如果 `script/config.yaml` 不存在，脚本会自动创建一个空配置。请编辑 `script/config.yaml`，例如：

```yaml
services:
  - mysql
  - redis
  - dbhub
  - kibana  # 会自动启动 elasticsearch
```

请填写 Compose 服务名，而不是文件名。Compose 会自动启动所选服务声明的 `depends_on` 依赖，脚本不会停止已在运行的容器。只有配置了 `portainer` 时，脚本才会等待 Portainer 并打印 setup token。`--no-start` 仍然只做准备，不启动容器。

> 在 PowerShell 里直接调用时 `bash` 走的是 WSL：请用正斜杠（`bash script/start.sh`），并确保 Docker Desktop 已开启对应发行版的 WSL Integration。

**方式二：手动执行**（PowerShell）

```powershell
# 1. 创建外部网络（已存在则跳过；compose 中 dev_net 声明为 external）
docker network create dev_net

# 2. 必须在启动前准备 DBHub 配置：dbhub.yml 直接挂载 dbhub.toml，
#    文件缺失时 Docker 会把它建成空目录，导致容器启动失败
copy conf\dbhub\dbhub.example.toml conf\dbhub\dbhub.toml

# 3. 启动默认服务（mysql / redis / dbhub / portainer），首次会拉取镜像
docker compose up -d

# 4. 获取 Portainer 的 setup token（每次启动都会打印在容器日志里）
docker compose logs portainer
```

打开 <http://localhost:19000>，粘贴日志中的 `setup_token` 并创建管理员账号——需在容器启动后 5 分钟内完成；若已锁定，执行 `docker compose restart portainer` 会生成新的 token。

> `compose.yml` 中 `dev_net` 声明为 `external`，因此启动 Compose 前网络必须已存在。启动脚本会在需要时创建网络，由 Docker 自动分配网段；已有 `dev_net` 会直接复用，不做改动。

## 服务清单

| 服务 | 容器名 | 镜像 | 宿主机端口 | 直接执行 `docker compose up -d` 时启动 |
| --- | --- | --- | --- | --- |
| `mysql` | `common-mysql` | `mysql:8.0` | 13306 → 3306 | 是（必需） |
| `redis` | `common-redis` | `redis:7.0.4` | 16379 → 6379 | 是 |
| `dbhub` | `common-dbhub` | `bytebase/dbhub:latest` | 18080 → 8080 | 是 |
| `portainer` | `common-portainer` | `portainer/portainer-ce:lts` | 19000 → 9000 | 是 |
| `nginx` | `common-nginx` | `nginx:1.24.0` | 80 / 443 | 否 |
| `elasticsearch` | `common-elasticsearch` | `elasticsearch:8.11.0` | 19200 / 19300 | 是 |
| `kibana` | `common-kibana` | `kibana:8.11.0` | 15601 → 5601 | 是 |
| `qdrant` | `qdrant` | `qdrant/qdrant:latest` | 6333 / 6334 | 否 |
| `milvus` | `common-milvus` | `milvusdb/milvus:v2.4.15` | 19530 → 9091 | 否 |
| `n8n` | `common-n8n` | `docker.n8n.io/n8nio/n8n` | 15678 → 5678 | 否 |
| `unsloth` | `common-unsloth` | `unsloth/unsloth:latest` | 8000 / 8888 | 否（GPU） |
| `unsloth-rocm` | `common-unsloth-rocm` | `unsloth/unsloth-rocm:latest` | 8000 / 8888 | 否（GPU） |

标记为「否」的服务带有 `profiles: ["optional"]`。启动脚本仍只启动 `script/config.yaml` 中列出的服务。手动使用 Compose 时，可执行 `docker compose --profile optional up -d <服务名>` 启动这些服务。

## Portainer

- 地址：<http://localhost:19000>（局域网可用 `http://本机IP:19000`）
- **首次访问**：初始化页面要求输入 *setup token*，它在每次容器启动时打印到日志（`docker compose logs portainer`，找 `setup_token=...` 一行）。粘贴后在容器启动后 5 分钟内创建管理员账号；若已锁定，`docker compose restart portainer` 会生成新 token
- 该 token 用于防止局域网内其它人抢先创建管理员。网络可信时可在 `services/portainer.yml` 中加 `command: ["--no-setup-token"]` 关闭
- 通过 `/var/run/docker.sock` 接入 Docker 引擎，自身数据保存在 `./data/portainer`
- 命令行（`docker compose up`）启动的服务在 Portainer 中显示为 "Limited"：仍可启停容器、查看日志、进入控制台

## MySQL / Redis

| 服务 | 地址 | 账号 | 密码 |
| --- | --- | --- | --- |
| MySQL | `localhost:13306` | `root` | `123456` |
| Redis | `localhost:16379` | — | `dev123456` |

其它项目以容器方式接入时，把 networks 改为 `dev_net`；用宿主机网关地址连接（容器内也可以用 `host.docker.internal`）：

```bash
docker network inspect dev_net --format '{{range .IPAM.Config}}{{println .Gateway}}{{end}}'

mysql -h 127.0.0.1 -P 13306 -uroot -p123456
redis-cli -h 127.0.0.1 -p 16379 -a dev123456
```

## DBHub 数据库 MCP Server

以常驻容器方式运行（HTTP 传输），供 Trae / Codex 等 MCP 客户端连接，无需本机 Node 环境。

- 容器 `common-dbhub`，镜像 `bytebase/dbhub`
- MCP 端点：`http://localhost:18080/mcp`（监听所有网卡，局域网用 `http://本机IP:18080/mcp`；**未加鉴权**，请确保网络可信）
- 健康检查：`http://localhost:18080/healthz`
- 配置：`conf/dbhub/dbhub.toml`（含真实凭据，已被 .gitignore 忽略），模板见 `dbhub.example.toml`；修改后**热重载**，无需重启容器

已配置的数据源（多源模式；工具名为 `execute_sql_<源id>` / `search_objects_<源id>`，id 中的连字符会转成下划线）：

| 源 id | 说明 |
| --- | --- |
| `local` | 本地 MySQL（`common-mysql`，容器内经 `host.docker.internal:13306` 访问） |
| `test-tree` | 远程测试服（树中央独立站） |
| `prod-tree` | 远程正式服（树中央独立站） |
| `likeprompt` | 提示词分享库 |
| `answer` | 上课点名回答问题助手（爪印星球） |
| `safe` | 联盟培训系统正式服 |
| `cs_agent`、`mcp-services`、`evaldesk` | 远程源，`lazy = true` |

`local` 源依赖 `services/dbhub.yml` 里的 `extra_hosts`（`host.docker.internal` → `host-gateway`）——Linux 原生 Docker 默认没有该域名，此配置是必需的。

`search_objects_*` 只读（查表结构），`execute_sql_*` 可执行 SQL；远程源均为 `lazy = true`，启动时不强连，避免连不上导致进程退出。

客户端配置：

Trae（`mcp.json`）：

```json
{ "mcpServers": { "dbhub": { "url": "http://localhost:18080/mcp" } } }
```

Codex CLI（`~/.codex/config.toml`）：

```toml
[mcp_servers.dbhub]
url = "http://localhost:18080/mcp"
startup_timeout_sec = 20
tool_timeout_sec = 120   # Doris 等远程源首次查询可能较慢
```

运维命令：

```bash
docker logs -f common-dbhub
docker inspect --format '{{.State.Health.Status}}' common-dbhub
docker compose up -d dbhub
```

## Elasticsearch / Kibana

- ES：`http://localhost:19200`，用户名 `elastic`，密码 `dev123456`
- Kibana：`http://localhost:15601`，同一账号密码（界面已设为中文）

```bash
curl -u elastic:dev123456 http://localhost:19200/_cluster/health?pretty

curl -u elastic:dev123456 -X PUT http://localhost:19200/my_index \
  -H "Content-Type: application/json" \
  -d '{"settings":{"number_of_shards":1,"number_of_replicas":0}}'

curl -u elastic:dev123456 -X POST http://localhost:19200/my_index/_doc/1 \
  -H "Content-Type: application/json" \
  -d '{"title":"Hello Elasticsearch","content":"第一条数据"}'

curl -u elastic:dev123456 "http://localhost:19200/my_index/_search?pretty" \
  -H "Content-Type: application/json" \
  -d '{"query":{"match":{"title":"Hello"}}}'
```

也可以在 Kibana 的 Dev Tools 里直接执行 DSL 查询。

## 向量数据库

**Qdrant**：REST `http://localhost:6333`，gRPC 6334，Web 控制台 <http://localhost:6333/dashboard>，数据在 `./data/qdrant_storage`。

**Milvus**（单机模式）：宿主端口 `19530` 映射到容器 `9091`（HTTP/健康检查），数据在 `./data/milvus`。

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
collection.insert([vectors, [f"内容{i}" for i in range(10)]])
collection.flush()

results = collection.search(
    data=vectors[0:1], anns_field="embedding",
    param={"metric_type": "L2", "params": {"nprobe": 10}},
    limit=5, output_fields=["content"],
)
print(results)
```

## n8n 自动化工作流

访问 <http://localhost:15678>，时区已设为 `Asia/Shanghai`，数据在 `./data/n8n`。

## Unsloth LLM 微调（仅 GPU 机器）

> 官方文档：<https://unsloth.ai/docs/get-started/install/docker>

两个变体共用同一套数据目录和端口，按显卡类型二选一启动。均为 `profiles: ["optional"]`，默认不启动。

| 服务 | 显卡 | 镜像 | 宿主机要求 |
| --- | --- | --- | --- |
| `unsloth` | NVIDIA | `unsloth/unsloth:latest` | NVIDIA 驱动 + nvidia-container-toolkit |
| `unsloth-rocm` | AMD（ROCm） | `unsloth/unsloth-rocm:latest` | `/dev/kfd`、`/dev/dri` 设备节点及 `video`/`render` 用户组 |

```bash
docker compose --profile optional up -d unsloth        # NVIDIA
docker compose --profile optional up -d unsloth-rocm   # AMD
```

- Web UI / API：<http://localhost:8000> —— JupyterLab：<http://localhost:8888>（密码来自 `services/unsloth*.yml` 的 `JUPYTER_PASSWORD`，部署前把 `change-me` 占位符改掉）
- 工作区：`./data/unsloth/workspace`（挂载为 `/workspace/host`）—— HuggingFace 缓存：`~/.cache/huggingface` —— Studio 资源：`./data/unsloth/unsloth-studio`
- 镜像体积达数 GB，首次 `up` 拉取耗时较长；两个服务绑定相同宿主机端口，同一台机器上不要同时启动

## 目录结构

```
compose.yml           统一入口：仅 networks + include 列表
services/*.yml        每个服务一个文件，可独立维护与启停
script/               start.sh 一键初始化与启动
conf/                 各服务配置文件
data/                 各服务数据与日志（挂载目录）
```

`include` 中必须显式写 `project_directory: .`，否则被包含文件里 `./data` 等相对路径会以 `services/` 为基准解析，导致挂载路径错位。

## 常用命令

```bash
docker compose up -d                                  # 启动默认服务
docker compose ps                                     # 查看状态
docker compose logs -f --tail=100 <服务名>             # 查看日志
docker compose --profile optional up -d <服务名>       # 启动可选服务
docker compose stop <服务名>                           # 停止单个服务
docker compose down                                   # 停止并删除所有容器（数据保留）
```
