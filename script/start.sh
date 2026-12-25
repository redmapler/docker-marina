#!/usr/bin/env bash
# =============================================================================
# docker-marina: local Docker Compose environment bootstrap
#
# Steps:
#   1. Check Docker CLI / engine / Compose v2
#   2. Create the external network dev_net with a Docker-assigned subnet, or reuse it if it exists
#   3. Generate conf/dbhub/dbhub.toml (copied from the template if missing)
#   4. Read script/config.yaml and start only the configured services
#   5. Poll Portainer only when it is included in the configured services
#
# Usage (on Windows run it from Git Bash or WSL):
#   bash script/start.sh              # prepare + start configured services
#   bash script/start.sh --no-start   # prepare only, do not start containers
#   bash script/start.sh --help       # show this help
#
# Optional environment variables:
#   WAIT_SECONDS    Seconds to wait for Portainer, default 180
# =============================================================================

set -euo pipefail

# ------------------------------------------------------------------------- 基础
# 脚本可能被从任意目录调用，统一切到项目根目录（本脚本位于 <root>/script/）
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"

# 在 Windows 命令行（PowerShell / cmd）里执行 `bash` 实际会进入 WSL，项目目录被
# Docker Desktop 映射成 /mnt/wsl/docker-desktop-bind-mounts/<发行版>/<hash>。这个路径
# 不能作为 compose 项目目录（项目名会退化成 hash，与显式 container_name 冲突，报
# "container name ... already in use"），所以先归一化成 WSL 侧真实路径
# /mnt/<盘符>/...（正常路径原样返回）。
normalize_root_dir() {
    local abs="$1" win drive rest

    [[ "$abs" == /mnt/wsl/docker-desktop-bind-mounts/* ]] || { printf '%s\n' "$abs"; return 0; }
    command -v wslpath >/dev/null 2>&1 || return 1

    # wslpath 反推 Windows 路径：/mnt/wsl/.../hash -> D:\envs\docker-marina
    win="$(wslpath -w "$abs" 2>/dev/null || true)"
    [[ "$win" =~ ^([A-Za-z]):\\(.+)$ ]] || return 1

    drive="$(printf '%s' "${BASH_REMATCH[1]}" | tr '[:upper:]' '[:lower:]')"
    rest="${BASH_REMATCH[2]//\\//}"
    printf '/mnt/%s/%s\n' "$drive" "$rest"
}

ROOT_DIR_NORMALIZED=""
if ! ROOT_DIR_NORMALIZED="$(normalize_root_dir "$ROOT_DIR")"; then
    # 此时 warn/die 尚未定义，直接用 stderr 输出
    printf '[FAIL] Docker Desktop internal mount path detected, cannot resolve the project directory: %s\n' "$ROOT_DIR" >&2
    printf '[FAIL] Run this from Git Bash, or cd into the project directory in a WSL terminal (e.g. /mnt/d/envs/docker-marina) first\n' >&2
    exit 1
fi
ROOT_DIR="$ROOT_DIR_NORMALIZED"
[ -f "$ROOT_DIR/compose.yml" ] || {
    printf '[FAIL] compose.yml not found in the resolved project directory: %s\n' "$ROOT_DIR" >&2
    exit 1
}
cd "$ROOT_DIR"

NETWORK_NAME="dev_net"
START_CONFIG="script/config.yaml"
DBHUB_TPL="conf/dbhub/dbhub.example.toml"
DBHUB_CFG="conf/dbhub/dbhub.toml"
# Portainer 状态接口（容器 9000 端口映射到宿主机 19000），用于判断是否就绪
PORTAINER_STATUS="http://127.0.0.1:19000/api/status"
HEALTH_TIMEOUT="${WAIT_SECONDS:-180}"

NO_START=0
START_SERVICES=()

# 终端着色：仅在交互终端启用，避免重定向到文件时出现转义字符
if [ -t 1 ]; then
    C_INFO=$'\033[36m'; C_OK=$'\033[32m'; C_WARN=$'\033[33m'; C_ERR=$'\033[31m'; C_OFF=$'\033[0m'
else
    C_INFO=''; C_OK=''; C_WARN=''; C_ERR=''; C_OFF=''
fi

info() { printf '%s[INFO]%s %s\n' "$C_INFO" "$C_OFF" "$*"; }
ok()   { printf '%s[ OK ]%s %s\n' "$C_OK" "$C_OFF" "$*"; }
warn() { printf '%s[WARN]%s %s\n' "$C_WARN" "$C_OFF" "$*" >&2; }
die()  { printf '%s[FAIL]%s %s\n' "$C_ERR" "$C_OFF" "$*" >&2; exit 1; }

usage() {
    # 直接复用文件头部的注释说明（第 2~20 行）
    sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

# ------------------------------------------------------------------------- 参数
while [ $# -gt 0 ]; do
    case "$1" in
        --no-start) NO_START=1 ;;
        -h|--help)  usage; exit 0 ;;
        *) die "Unknown argument: $1 (see --help)" ;;
    esac
    shift
done

# --------------------------------------------------------------------- 配置文件
# 读取简单 YAML 列表，避免依赖 yq，保证 Git Bash、WSL 和 Linux 都能运行。
read_start_config() {
    if [ ! -f "$START_CONFIG" ]; then
        printf '%s\n' '# 启动服务列表。留空时，bash script/start.sh 只做准备，不启动容器。' 'services: []' > "$START_CONFIG"
        warn "Created empty start config: $START_CONFIG"
    fi

    local in_services=0 line service
    while IFS= read -r line || [ -n "$line" ]; do
        if [[ "$line" =~ ^[[:space:]]*services:[[:space:]]*\[\][[:space:]]*(#.*)?$ ]]; then
            in_services=0
            continue
        fi
        if [[ "$line" =~ ^[[:space:]]*services:[[:space:]]*$ ]]; then
            in_services=1
            continue
        fi
        [ "$in_services" -eq 1 ] || continue
        [[ "$line" =~ ^[[:space:]]*-([[:space:]]*)([a-zA-Z0-9_-]+)[[:space:]]*(#.*)?$ ]] || {
            [[ -z "${line//[[:space:]]/}" || "$line" =~ ^[[:space:]]*# ]] && continue
            die "Invalid services entry in $START_CONFIG: $line"
        }
        service="${BASH_REMATCH[2]}"
        START_SERVICES+=("$service")
    done < "$START_CONFIG"
}

validate_start_services() {
    [ "${#START_SERVICES[@]}" -eq 0 ] && return 0

    local available service found available_service
    available="$(docker compose --profile '*' config --services)" || die "Unable to list Compose services"
    for service in "${START_SERVICES[@]}"; do
        found=0
        while IFS= read -r available_service; do
            if [ "${available_service%$'\r'}" = "$service" ]; then
                found=1
                break
            fi
        done <<< "$available"
        [ "$found" -eq 1 ] || die "Unknown service '$service' in $START_CONFIG"
    done
}

# ----------------------------------------------------------------------- 步骤 1
# 环境检查：缺任何一项都直接失败，避免后面报出难懂的错误
check_docker() {
    info "Checking Docker environment"
    command -v docker >/dev/null 2>&1 || die "docker command not found; install Docker Desktop and make sure it is on PATH"
    docker info >/dev/null 2>&1 || die "Cannot connect to the Docker engine; make sure Docker Desktop is running"
    docker compose version >/dev/null 2>&1 || die "Docker Compose v2 is unavailable ('docker compose' is required, not docker-compose)"
    ok "Docker and Compose are available"
}

# ----------------------------------------------------------------------- 步骤 2
# 外部网络已存在则复用，否则由 Docker 自动分配网段
ensure_network() {
    if docker network inspect "$NETWORK_NAME" >/dev/null 2>&1; then
        ok "External network $NETWORK_NAME already exists, reusing it"
        return 0
    fi

    docker network create "$NETWORK_NAME" >/dev/null
    ok "Created external network $NETWORK_NAME with a Docker-assigned subnet"
}

# ----------------------------------------------------------------------- 步骤 3
# DBHub 真实配置含凭据，不入库（.gitignore 已忽略），缺失时从模板生成
ensure_dbhub_config() {
    [ -f "$DBHUB_TPL" ] || die "DBHub config template not found: $DBHUB_TPL"
    if [ -f "$DBHUB_CFG" ]; then
        ok "$DBHUB_CFG already exists (the container hot-reloads on change, no restart needed)"
        return 0
    fi
    cp "$DBHUB_TPL" "$DBHUB_CFG"
    warn "Generated $DBHUB_CFG from the template; fill in the real database credentials before using DBHub"
}

# ----------------------------------------------------------------------- 步骤 4
# 只启动配置文件列出的服务，Compose 会自动处理 depends_on 依赖
start_services() {
    info "Validating compose config"
    docker compose config --quiet || die "compose config validation failed; check services/*.yml and .env"
    ok "compose config is valid"

    if [ "${#START_SERVICES[@]}" -eq 0 ]; then
        ok "No services configured in $START_CONFIG; no containers started"
        return 0
    fi

    info "Starting configured services: ${START_SERVICES[*]}"
    docker compose up -d "${START_SERVICES[@]}"
    ok "Start command issued"
}

# ----------------------------------------------------------------------- 步骤 5
# 轮询 Portainer 状态接口：优先 curl 实际请求；无 curl 时退回检查容器是否在运行
# （Portainer 官方镜像不带 healthcheck，读不到 Health 状态）
wait_for_portainer() {
    info "Waiting for Portainer (up to ${HEALTH_TIMEOUT}s): $PORTAINER_STATUS"
    local elapsed=0
    while [ "$elapsed" -lt "$HEALTH_TIMEOUT" ]; do
        if command -v curl >/dev/null 2>&1; then
            if curl -fsS --max-time 3 "$PORTAINER_STATUS" >/dev/null 2>&1; then
                printf '\n'
                ok "Portainer is ready"
                return 0
            fi
        else
            if docker inspect --format '{{.State.Running}}' common-portainer 2>/dev/null | grep -q true; then
                printf '\n'
                ok "Portainer container is running"
                return 0
            fi
        fi
        sleep 3
        elapsed=$((elapsed + 3))
        printf '.'
    done
    printf '\n'
    warn "Timed out: Portainer may still be starting"
    warn "Troubleshoot with: docker compose logs --tail=50 portainer"
    return 1
}

# Portainer 尚未初始化管理员时，每次启动都会在日志里打印 setup_token，首次访问需粘贴到页面。
# 容器重启过多次时日志里会有多个 token，只有最后一个有效，所以取最后一条匹配。
print_setup_token() {
    local token
    token="$(docker compose logs --no-log-prefix portainer 2>/dev/null \
        | grep -oE 'setup_token=[0-9a-f]+' | tail -n1 | cut -d= -f2 || true)"
    [ -n "$token" ] || return 0   # 已初始化过管理员则不再打印 token
    ok "Portainer setup token (paste it when creating the admin user, within 5 minutes): $token"
    info "If the page says it is locked: 'docker compose restart portainer' prints a new token"
}

# ------------------------------------------------------------------------- 汇总
print_summary() {
    local running_services service endpoint printed=0
    printf '\n'
    docker compose ps
    running_services="$(docker compose --profile '*' ps --status running --services)"

    while IFS='|' read -r service endpoint; do
        grep -Fxq -- "$service" <<< "${running_services//$'\r'/}" || continue
        if [ "$printed" -eq 0 ]; then
            printf '\nURLs:\n'
            printed=1
        fi
        printf '%s\n' "$endpoint"
    done <<'EOF'
portainer|  Portainer    http://localhost:19000   (LAN: http://<host-IP>:19000; setup token required on first visit)
nginx|  Nginx        http://localhost
dbhub|  DBHub MCP    http://localhost:18080/mcp   (health check /healthz, no authentication)
mysql|  MySQL        localhost:13306   root / 123456
redis|  Redis        localhost:16379   password dev123456
elasticsearch|  Elasticsearch http://localhost:19200
kibana|  Kibana       http://localhost:15601
qdrant|  Qdrant       http://localhost:6333
milvus|  Milvus       localhost:19530
n8n|  n8n           http://localhost:15678
EOF
}

# --------------------------------------------------------------------------- 主流程
main() {
    printf '%s\n' "Project directory: $ROOT_DIR"

    # WSL 下的 docker CLI 会把 ./data 等相对挂载解析成 /mnt/... 路径，
    # 与 Windows 侧（Git Bash / PowerShell）创建的容器不一致，切换执行环境会触发一次容器重建
    if [ "$(uname -s)" = "Linux" ] && grep -qi microsoft /proc/version 2>/dev/null; then
        warn "Running inside WSL: relative mounts resolve to /mnt/..., which differs from containers created on the Windows side;"
        warn "switching between Git Bash and WSL re-creates containers - stick to one environment"
    fi

    read_start_config
    check_docker
    validate_start_services

    ensure_network
    ensure_dbhub_config

    if [ "$NO_START" = "1" ]; then
        ok "Preparation done (--no-start, no containers started)"
        return 0
    fi

    start_services
    if printf '%s\n' "${START_SERVICES[@]}" | grep -qx portainer; then
        wait_for_portainer || exit 1
        print_setup_token
    fi
    print_summary
}

main "$@"
