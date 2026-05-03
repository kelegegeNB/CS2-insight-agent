#!/usr/bin/env bash
# ============================================================================
#  CS2 洞察智能体 — 一键自动化部署脚本
#  支持: Ubuntu 20.04+, Debian 11+, CentOS 8+, Rocky/Alma 8+, Fedora
#  用法: sudo ./deploy.sh [命令]
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="${SCRIPT_DIR}"

APP_NAME="cs2-insight"
APP_PORT="${CS2_INSIGHT_PORT:-8000}"
APP_HOST="${CS2_INSIGHT_HOST:-0.0.0.0}"
APP_USER="${CS2_INSIGHT_USER:-cs2insight}"
APP_DIR="/opt/${APP_NAME}"
VENV_DIR="${APP_DIR}/venv"
REPO_URL="${CS2_INSIGHT_REPO_URL:-}"
BRANCH="${CS2_INSIGHT_BRANCH:-main}"
NODE_VERSION="20"
NGINX_PORT="${CS2_INSIGHT_NGINX_PORT:-80}"
WITH_RECORDING="${CS2_INSIGHT_WITH_RECORDING:-auto}"
LOG_FILE="/tmp/${APP_NAME}-deploy-$(date +%Y%m%d-%H%M%S).log"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
ORANGE='\033[0;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

DEPLOY_START_TIME=""
OS_ID="unknown"
OS_VERSION="unknown"
HAS_CS2=false
HAS_XDOTOOL=false
HAS_XVFB=false
HAS_OBS=false
HAS_FFMPEG=false

log_info()  { echo -e "${GREEN}[INFO]${NC}  $*" | tee -a "$LOG_FILE"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC}  $*" | tee -a "$LOG_FILE"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*" | tee -a "$LOG_FILE"; }
log_step()  { echo -e "\n${ORANGE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}" | tee -a "$LOG_FILE"; echo -e "${CYAN}  $*${NC}" | tee -a "$LOG_FILE"; echo -e "${ORANGE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}\n" | tee -a "$LOG_FILE"; }
log_ok()    { echo -e "  ${GREEN}✔${NC} $*" | tee -a "$LOG_FILE"; }
log_fail()  { echo -e "  ${RED}✘${NC} $*" | tee -a "$LOG_FILE"; }
log_cmd()   { echo -e "  ${DIM}→ $*${NC}" | tee -a "$LOG_FILE"; }

run_cmd() {
    local desc="$1"; shift
    echo -e "  ${CYAN}▸${NC} ${desc}..." | tee -a "$LOG_FILE"
    if "$@" >> "$LOG_FILE" 2>&1; then
        log_ok "${desc}"
        return 0
    else
        local rc=$?
        log_fail "${desc} (exit code: ${rc})"
        echo -e "  ${DIM}查看日志: tail -50 $LOG_FILE${NC}"
        return $rc
    fi
}

run_cmd_warn() {
    local desc="$1"; shift
    echo -e "  ${CYAN}▸${NC} ${desc}..." | tee -a "$LOG_FILE"
    if "$@" >> "$LOG_FILE" 2>&1; then
        log_ok "${desc}"
    else
        local rc=$?
        log_warn "${desc} 失败 (非致命，继续)"
        return 0
    fi
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "此脚本需要 root 权限运行"
        echo "  请使用: sudo $0 ${1:-deploy}"
        exit 1
    fi
}

detect_os() {
    if [[ -f /etc/os-release ]]; then
        . /etc/os-release
        OS_ID="${ID:-unknown}"
        OS_VERSION="${VERSION_ID:-unknown}"
    elif [[ -f /etc/redhat-release ]]; then
        OS_ID="rhel"
        OS_VERSION="unknown"
    fi
    log_info "操作系统: ${BOLD}${OS_ID} ${OS_VERSION}${NC}"
    log_info "内核: $(uname -r)  架构: $(uname -m)"
    log_info "部署日志: ${LOG_FILE}"
}

detect_cs2() {
    local cs2_candidates=(
        "${HOME}/.steam/steam/steamapps/common/Counter-Strike Global Offensive/game/bin/linuxsteamrt64/cs2"
        "${HOME}/.local/share/Steam/steamapps/common/Counter-Strike Global Offensive/game/bin/linuxsteamrt64/cs2"
        "/opt/steam/steamapps/common/Counter-Strike Global Offensive/game/bin/linuxsteamrt64/cs2"
    )
    for p in "${cs2_candidates[@]}"; do
        if [[ -x "$p" ]]; then
            HAS_CS2=true
            log_ok "检测到 CS2: $p"
            return
        fi
    done
    log_info "未检测到 CS2（录制功能需要 CS2，Web 服务不受影响）"
}

detect_recording_deps() {
    command -v xdotool &>/dev/null && HAS_XDOTOOL=true || HAS_XDOTOOL=false
    command -v Xvfb &>/dev/null && HAS_XVFB=true || HAS_XVFB=false
    command -v obs &>/dev/null && HAS_OBS=true || HAS_OBS=false
    command -v ffmpeg &>/dev/null && HAS_FFMPEG=true || HAS_FFMPEG=false
}

# ============================================================================
#  系统依赖安装
# ============================================================================

install_system_deps_debian() {
    log_step "安装系统依赖 (Debian/Ubuntu)"
    export DEBIAN_FRONTEND=noninteractive

    log_info "更新软件源..."
    apt-get update -qq >> "$LOG_FILE" 2>&1 || log_warn "apt update 失败（继续）"

    log_info "安装基础依赖..."
    apt-get install -y \
        python3 python3-pip python3-venv \
        curl wget git unzip rsync \
        build-essential pkg-config \
        nginx \
        ufw \
        ca-certificates gnupg \
        ffmpeg \
        >> "$LOG_FILE" 2>&1
    if [[ $? -eq 0 ]]; then
        log_ok "基础依赖 (python3, nginx, ffmpeg 等)"
    else
        log_error "基础依赖安装失败，请检查: tail -100 $LOG_FILE"
        exit 1
    fi

    if [[ "${WITH_RECORDING}" != "no" ]]; then
        log_info "安装录制环境依赖..."
        apt-get install -y xdotool xvfb x11-utils >> "$LOG_FILE" 2>&1 || log_warn "xdotool/Xvfb 安装失败"

        if ! command -v obs &>/dev/null; then
            log_info "安装 OBS Studio (可能需要几分钟)..."
            add-apt-repository -y ppa:obsproject/obs-studio >> "$LOG_FILE" 2>&1 || true
            apt-get update -qq >> "$LOG_FILE" 2>&1 || true
            apt-get install -y obs-studio >> "$LOG_FILE" 2>&1 || log_warn "OBS Studio 安装失败，请手动: sudo apt install obs-studio"
        fi
        command -v obs &>/dev/null && log_ok "OBS Studio" || log_warn "OBS Studio 未安装"
        command -v xdotool &>/dev/null && log_ok "xdotool" || log_warn "xdotool 未安装"
        command -v Xvfb &>/dev/null && log_ok "Xvfb" || log_warn "Xvfb 未安装"
    fi

    command -v ffmpeg &>/dev/null && log_ok "ffmpeg" || log_warn "ffmpeg 未安装"
    log_ok "系统依赖安装完成"
}

install_system_deps_rhel() {
    log_step "安装系统依赖 (RHEL/CentOS/Fedora)"
    local pkg_mgr="yum"
    if command -v dnf &>/dev/null; then
        pkg_mgr="dnf"
    fi

    log_info "安装基础依赖..."
    $pkg_mgr install -y \
        python3 python3-pip \
        curl wget git unzip rsync \
        gcc make pkg-config \
        nginx \
        firewalld \
        ca-certificates \
        ffmpeg \
        >> "$LOG_FILE" 2>&1
    if [[ $? -eq 0 ]]; then
        log_ok "基础依赖"
    else
        log_error "基础依赖安装失败，请检查: tail -100 $LOG_FILE"
        exit 1
    fi

    if [[ "${WITH_RECORDING}" != "no" ]]; then
        log_info "安装录制环境依赖..."
        $pkg_mgr install -y xdotool xorg-x11-server-Xvfb x11-utils >> "$LOG_FILE" 2>&1 || log_warn "xdotool/Xvfb 安装失败"

        if ! command -v obs &>/dev/null; then
            $pkg_mgr install -y obs-studio >> "$LOG_FILE" 2>&1 || log_warn "OBS Studio 安装失败"
        fi
    fi

    log_ok "系统依赖安装完成"
}

install_nodejs() {
    if command -v node &>/dev/null; then
        local current_ver
        current_ver=$(node -v | cut -d. -f1 | tr -d 'v')
        if [[ "${current_ver}" -ge "${NODE_VERSION}" ]]; then
            log_ok "Node.js $(node -v) 已安装"
            return 0
        fi
    fi

    log_step "安装 Node.js ${NODE_VERSION}"
    if [[ "${OS_ID}" == "debian" || "${OS_ID}" == "ubuntu" || "${OS_ID}" == "linuxmint" || "${OS_ID}" == "pop" ]]; then
        curl -fsSL https://deb.nodesource.com/setup_${NODE_VERSION}.x | bash - >> "$LOG_FILE" 2>&1 || {
            log_error "NodeSource 安装脚本失败"
            exit 1
        }
        apt-get install -y nodejs >> "$LOG_FILE" 2>&1 || {
            log_error "Node.js 安装失败"
            exit 1
        }
    else
        curl -fsSL https://rpm.nodesource.com/setup_${NODE_VERSION}.x | bash - >> "$LOG_FILE" 2>&1 || {
            log_error "NodeSource 安装脚本失败"
            exit 1
        }
        yum install -y nodejs >> "$LOG_FILE" 2>&1 || dnf install -y nodejs >> "$LOG_FILE" 2>&1 || {
            log_error "Node.js 安装失败"
            exit 1
        }
    fi

    if command -v node &>/dev/null; then
        log_ok "Node.js $(node -v)"
    else
        log_error "Node.js 安装失败"
        exit 1
    fi
}

# ============================================================================
#  应用部署
# ============================================================================

setup_app_user() {
    if id "${APP_USER}" &>/dev/null; then
        log_ok "用户 ${APP_USER} 已存在"
        return 0
    fi
    log_info "创建应用用户 ${APP_USER}..."
    useradd -r -m -s /bin/bash "${APP_USER}" 2>/dev/null || \
    useradd -r -s /bin/bash "${APP_USER}" 2>/dev/null || true

    if [[ "${WITH_RECORDING}" != "no" ]]; then
        usermod -aG video "${APP_USER}" 2>/dev/null || true
    fi
    log_ok "用户 ${APP_USER}"
}

deploy_code() {
    log_step "部署项目代码"

    if [[ -n "${REPO_URL}" ]]; then
        log_info "从 Git 仓库拉取: ${REPO_URL} (${BRANCH})"
        if [[ -d "${APP_DIR}/.git" ]]; then
            cd "${APP_DIR}"
            git fetch --all --prune >> "$LOG_FILE" 2>&1 || log_warn "git fetch 失败"
            git reset --hard "origin/${BRANCH}" >> "$LOG_FILE" 2>&1 || log_warn "git reset 失败"
        else
            rm -rf "${APP_DIR}"
            git clone -b "${BRANCH}" "${REPO_URL}" "${APP_DIR}" >> "$LOG_FILE" 2>&1 || {
                log_error "git clone 失败"
                exit 1
            }
        fi
        log_ok "代码已部署"
    else
        log_info "从本地目录同步: ${PROJECT_DIR}"
        mkdir -p "${APP_DIR}"
        rsync -a --delete \
            --exclude='node_modules' \
            --exclude='__pycache__' \
            --exclude='.venv' \
            --exclude='venv' \
            --exclude='*.pyc' \
            --exclude='.git' \
            --exclude='cs2-insight.db' \
            --exclude='*.dem' \
            --exclude='logs/' \
            "${PROJECT_DIR}/" "${APP_DIR}/" >> "$LOG_FILE" 2>&1 || {
            log_error "rsync 同步失败"
            exit 1
        }
        log_ok "代码已同步"
    fi

    mkdir -p "${APP_DIR}/logs" "${APP_DIR}/clips"
    chown -R "${APP_USER}:${APP_USER}" "${APP_DIR}"
}

setup_backend() {
    log_step "配置 Python 后端环境"
    cd "${APP_DIR}/backend"

    if [[ ! -d "${VENV_DIR}" ]]; then
        python3 -m venv "${VENV_DIR}" >> "$LOG_FILE" 2>&1 || {
            log_error "Python venv 创建失败"
            exit 1
        }
        log_ok "虚拟环境已创建"
    else
        log_ok "虚拟环境已存在"
    fi

    log_info "安装 Python 依赖（可能需要几分钟）..."
    "${VENV_DIR}/bin/pip" install --upgrade pip >> "$LOG_FILE" 2>&1 || log_warn "pip 升级失败"
    "${VENV_DIR}/bin/pip" install -r requirements.txt >> "$LOG_FILE" 2>&1
    if [[ $? -ne 0 ]]; then
        log_error "Python 依赖安装失败，请检查: tail -100 $LOG_FILE"
        exit 1
    fi
    log_ok "Python 依赖安装完成"
}

build_frontend() {
    log_step "构建前端"
    cd "${APP_DIR}/frontend"

    log_info "安装 npm 依赖（可能需要几分钟）..."
    npm install --no-audit --no-fund --loglevel=error >> "$LOG_FILE" 2>&1
    if [[ $? -ne 0 ]]; then
        log_error "npm install 失败，请检查: tail -100 $LOG_FILE"
        exit 1
    fi
    log_ok "npm 依赖"

    log_info "执行 vite build..."
    npm run build >> "$LOG_FILE" 2>&1
    if [[ $? -ne 0 ]]; then
        log_error "前端构建失败，请检查: tail -100 $LOG_FILE"
        exit 1
    fi
    log_ok "前端构建完成"

    mkdir -p "${APP_DIR}/web"
    if [[ -d "${APP_DIR}/frontend/dist" ]]; then
        rm -rf "${APP_DIR}/web/"*
        cp -r "${APP_DIR}/frontend/dist/"* "${APP_DIR}/web/" 2>/dev/null || true
        log_ok "静态文件 → ${APP_DIR}/web/"
    fi

    chown -R "${APP_USER}:${APP_USER}" "${APP_DIR}/web"
}

create_config() {
    log_step "创建配置文件"
    CONFIG_FILE="${APP_DIR}/cs2-insight.config.json"

    if [[ -f "${CONFIG_FILE}" ]]; then
        log_ok "配置文件已存在，保留用户配置"
        return 0
    fi

    local cs2_path=""
    if [[ "${WITH_RECORDING}" != "no" ]]; then
        local cs2_candidates=(
            "${HOME}/.steam/steam/steamapps/common/Counter-Strike Global Offensive/game/bin/linuxsteamrt64/cs2"
            "${HOME}/.local/share/Steam/steamapps/common/Counter-Strike Global Offensive/game/bin/linuxsteamrt64/cs2"
        )
        for p in "${cs2_candidates[@]}"; do
            if [[ -x "$p" ]]; then
                cs2_path="$p"
                break
            fi
        done
    fi

    cat > "${CONFIG_FILE}" << EOF
{
  "obs": {
    "host": "localhost",
    "port": 4455,
    "password": ""
  },
  "llm": {
    "provider": "deepseek",
    "model": "deepseek-chat",
    "api_key": "",
    "base_url": null
  },
  "cs2_path": "${cs2_path}",
  "demo_directory": "",
  "ai_mode": false,
  "cs2_fps_max": 240,
  "recording_global_pacing": {},
  "default_record_warmup": {}
}
EOF
    chown "${APP_USER}:${APP_USER}" "${CONFIG_FILE}"
    log_ok "默认配置文件已创建"
}

# ============================================================================
#  服务配置
# ============================================================================

create_systemd_service() {
    log_step "配置 systemd 服务"

    local has_xvfb=false
    if [[ "${WITH_RECORDING}" != "no" ]] && command -v Xvfb &>/dev/null; then
        has_xvfb=true
        log_info "创建 Xvfb 虚拟显示服务..."
        cat > /etc/systemd/system/${APP_NAME}-xvfb.service << 'XVFBEOF'
[Unit]
Description=Xvfb Virtual Display for CS2 Insight Agent
After=network.target

[Service]
Type=simple
ExecStart=/usr/bin/Xvfb :99 -screen 0 1920x1080x24 -nolisten tcp -noreset
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
XVFBEOF
        systemctl daemon-reload
        systemctl enable ${APP_NAME}-xvfb.service 2>/dev/null || true
        systemctl restart ${APP_NAME}-xvfb.service 2>/dev/null || log_warn "Xvfb 服务启动失败"
        log_ok "Xvfb 虚拟显示 (DISPLAY=:99)"
    fi

    local after_deps="network.target network-online.target"
    local display_line=""
    if [[ "${has_xvfb}" == true ]]; then
        after_deps="${after_deps} ${APP_NAME}-xvfb.service"
        display_line="Environment=DISPLAY=:99"
    fi

    cat > /etc/systemd/system/${APP_NAME}.service << EOF
[Unit]
Description=CS2 Insight Agent - 智能电竞终端
After=${after_deps}
Wants=network-online.target

[Service]
Type=simple
User=${APP_USER}
Group=${APP_USER}
WorkingDirectory=${APP_DIR}/backend
Environment=CS2_INSIGHT_HOST=${APP_HOST}
Environment=CS2_INSIGHT_PORT=${APP_PORT}
Environment=CS2_INSIGHT_WEB_DIR=${APP_DIR}/web
Environment=CS2_INSIGHT_CONFIG=${APP_DIR}/cs2-insight.config.json
Environment=CS2_INSIGHT_LOG_DIR=${APP_DIR}/logs
Environment=PATH=${VENV_DIR}/bin:/usr/local/bin:/usr/bin:/bin
${display_line}
ExecStart=${VENV_DIR}/bin/python -m app.run_server
Restart=on-failure
RestartSec=5
StartLimitBurst=5
StartLimitIntervalSec=60
StandardOutput=journal
StandardError=journal
SyslogIdentifier=${APP_NAME}

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable ${APP_NAME}.service 2>/dev/null || log_warn "systemctl enable 失败"
    log_ok "systemd 服务已注册"
}

configure_nginx() {
    log_step "配置 Nginx 反向代理"

    if [[ ! -d /etc/nginx/sites-available ]]; then
        mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled
    fi

    cat > /etc/nginx/sites-available/${APP_NAME} << EOF
server {
    listen ${NGINX_PORT};
    server_name _;

    client_max_body_size 2G;

    gzip on;
    gzip_types text/plain text/css application/json application/javascript text/xml application/xml text/javascript image/svg+xml;
    gzip_min_length 256;

    location / {
        proxy_pass http://127.0.0.1:${APP_PORT};
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;

        proxy_connect_timeout 60s;
        proxy_send_timeout 300s;
        proxy_read_timeout 300s;

        proxy_buffering off;
    }

    location /api/demos/stream {
        proxy_pass http://127.0.0.1:${APP_PORT};
        proxy_http_version 1.1;
        proxy_set_header Connection '';
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_buffering off;
        proxy_cache off;
        chunked_transfer_encoding off;
        proxy_read_timeout 86400s;
    }

    location /api/demo/upload {
        proxy_pass http://127.0.0.1:${APP_PORT};
        client_max_body_size 2G;
        proxy_connect_timeout 300s;
        proxy_read_timeout 300s;
    }

    location /api/clips/ {
        proxy_pass http://127.0.0.1:${APP_PORT};
        proxy_buffering off;
    }

    location ~* ^/.+\\.(js|css|png|jpg|jpeg|gif|ico|svg|woff2?|ttf|eot)$ {
        proxy_pass http://127.0.0.1:${APP_PORT};
        expires 30d;
        add_header Cache-Control "public, immutable";
    }

    access_log /var/log/nginx/${APP_NAME}_access.log;
    error_log  /var/log/nginx/${APP_NAME}_error.log;
}
EOF

    if [[ ! -L /etc/nginx/sites-enabled/${APP_NAME} ]]; then
        ln -sf /etc/nginx/sites-available/${APP_NAME} /etc/nginx/sites-enabled/
    fi
    rm -f /etc/nginx/sites-enabled/default 2>/dev/null || true

    if nginx -t >> "$LOG_FILE" 2>&1; then
        log_ok "Nginx 配置验证通过"
    else
        log_error "Nginx 配置验证失败"
        nginx -t 2>&1 | tee -a "$LOG_FILE"
        log_warn "跳过 Nginx，可稍后手动修复"
    fi
}

configure_firewall() {
    if [[ "${OS_ID}" == "debian" || "${OS_ID}" == "ubuntu" || "${OS_ID}" == "linuxmint" || "${OS_ID}" == "pop" ]]; then
        log_step "配置防火墙 (UFW)"
        if command -v ufw &>/dev/null; then
            ufw --force enable >> "$LOG_FILE" 2>&1 || true
            ufw allow 22/tcp >> "$LOG_FILE" 2>&1 || true
            ufw allow "${NGINX_PORT}"/tcp >> "$LOG_FILE" 2>&1 || true
            ufw --force reload >> "$LOG_FILE" 2>&1 || true
            log_ok "UFW: 22/tcp, ${NGINX_PORT}/tcp"
        else
            log_warn "UFW 未安装，跳过防火墙配置"
        fi
    else
        log_step "配置防火墙 (firewalld)"
        if command -v firewall-cmd &>/dev/null; then
            systemctl start firewalld >> "$LOG_FILE" 2>&1 || true
            systemctl enable firewalld >> "$LOG_FILE" 2>&1 || true
            firewall-cmd --permanent --add-service=ssh >> "$LOG_FILE" 2>&1 || true
            firewall-cmd --permanent --add-port="${NGINX_PORT}"/tcp >> "$LOG_FILE" 2>&1 || true
            firewall-cmd --reload >> "$LOG_FILE" 2>&1 || true
            log_ok "firewalld: ssh, ${NGINX_PORT}/tcp"
        else
            log_warn "firewalld 未安装，跳过防火墙配置"
        fi
    fi
}

# ============================================================================
#  启动与健康检查
# ============================================================================

start_services() {
    log_step "启动服务"

    if [[ "${WITH_RECORDING}" != "no" ]] && command -v Xvfb &>/dev/null; then
        systemctl restart ${APP_NAME}-xvfb.service >> "$LOG_FILE" 2>&1 || true
    fi

    log_info "启动 ${APP_NAME} 服务..."
    systemctl restart ${APP_NAME}.service >> "$LOG_FILE" 2>&1
    if [[ $? -ne 0 ]]; then
        log_error "服务启动失败，查看日志:"
        journalctl -u ${APP_NAME}.service --no-pager -n 30
        exit 1
    fi

    log_info "等待服务就绪..."
    local retries=0
    while [[ ${retries} -lt 20 ]]; do
        if systemctl is-active --quiet ${APP_NAME}.service; then
            break
        fi
        retries=$((retries + 1))
        sleep 1
    done

    if systemctl is-active --quiet ${APP_NAME}.service; then
        local pid
        pid=$(systemctl show ${APP_NAME}.service --property=MainPID --value 2>/dev/null || echo "?")
        log_ok "${APP_NAME} 服务运行中 (PID: ${pid})"
    else
        log_error "服务启动超时，查看日志:"
        journalctl -u ${APP_NAME}.service --no-pager -n 30
        exit 1
    fi

    systemctl restart nginx >> "$LOG_FILE" 2>&1 || log_warn "Nginx 启动失败"
    if systemctl is-active --quiet nginx; then
        log_ok "Nginx 运行中"
    fi
}

health_check() {
    log_step "健康检查"

    local max_wait=20
    local elapsed=0
    while [[ ${elapsed} -lt ${max_wait} ]]; do
        if curl -sf -o /dev/null "http://127.0.0.1:${APP_PORT}/api/demos" 2>/dev/null; then
            log_ok "后端 API 响应正常 (port ${APP_PORT})"
            break
        fi
        sleep 1
        elapsed=$((elapsed + 1))
    done
    if [[ ${elapsed} -ge ${max_wait} ]]; then
        log_warn "后端 API 未在 ${max_wait}s 内响应（可能仍在初始化）"
    fi

    if curl -sf -o /dev/null "http://127.0.0.1:${NGINX_PORT}/" 2>/dev/null; then
        log_ok "Nginx 代理正常 (port ${NGINX_PORT})"
    else
        log_warn "Nginx 代理未响应"
    fi
}

# ============================================================================
#  部署摘要
# ============================================================================

show_summary() {
    local elapsed=0
    if [[ -n "${DEPLOY_START_TIME}" ]]; then
        elapsed=$(( SECONDS - DEPLOY_START_TIME ))
    fi

    PUBLIC_IP=$(curl -s --max-time 5 ifconfig.me 2>/dev/null || curl -s --max-time 5 icanhazip.com 2>/dev/null || echo "<公网IP>")
    local mem_total
    mem_total=$(free -h 2>/dev/null | awk '/^Mem:/{print $2}' || echo "?")
    local cpu_cores
    cpu_cores=$(nproc 2>/dev/null || echo "?")

    echo ""
    echo -e "${GREEN}╔════════════════════════════════════════════════════════════════════╗${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}                                                                    ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}  ${BOLD}${CYAN}CS2 洞察智能体 部署完成！${NC}                                          ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}                                                                    ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}╠════════════════════════════════════════════════════════════════════╣${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}  ${ORANGE}访问地址:${NC}   http://${PUBLIC_IP}                                 ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}  ${ORANGE}本地地址:${NC}   http://localhost:${NGINX_PORT}                            ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}  ${ORANGE}直连后端:${NC}   http://localhost:${APP_PORT}                            ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}                                                                    ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}╠════════════════════════════════════════════════════════════════════╣${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}  ${ORANGE}项目目录:${NC}   ${APP_DIR}                                      ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}  ${ORANGE}配置文件:${NC}   ${APP_DIR}/cs2-insight.config.json              ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}  ${ORANGE}日志目录:${NC}   ${APP_DIR}/logs                                   ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}  ${ORANGE}部署日志:${NC}   ${LOG_FILE}                              ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}  ${ORANGE}服务器:${NC}     ${cpu_cores}C / ${mem_total} RAM / ${OS_ID} ${OS_VERSION}                ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}  ${ORANGE}耗时:${NC}       ${elapsed}s                                           ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}                                                                    ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}╠════════════════════════════════════════════════════════════════════╣${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}  ${ORANGE}环境检测:${NC}                                                    ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}    ffmpeg:  $(if ${HAS_FFMPEG}; then echo "${GREEN}✔ 已安装${NC}"; else echo "${RED}✘ 未安装${NC}"; fi)                                    ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}    xdotool: $(if ${HAS_XDOTOOL}; then echo "${GREEN}✔ 已安装${NC}"; else echo "${RED}✘ 未安装${NC}"; fi)                                    ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}    Xvfb:    $(if ${HAS_XVFB}; then echo "${GREEN}✔ 已安装${NC}"; else echo "${RED}✘ 未安装${NC}"; fi)                                    ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}    OBS:     $(if ${HAS_OBS}; then echo "${GREEN}✔ 已安装${NC}"; else echo "${RED}✘ 未安装${NC}"; fi)                                    ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}    CS2:     $(if ${HAS_CS2}; then echo "${GREEN}✔ 已检测${NC}"; else echo "${YELLOW}○ 未检测${NC}"; fi)                                    ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}                                                                    ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}╠════════════════════════════════════════════════════════════════════╣${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}  ${ORANGE}常用命令:${NC}                                                    ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}    启动:   sudo systemctl start ${APP_NAME}                        ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}    停止:   sudo systemctl stop ${APP_NAME}                         ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}    重启:   sudo systemctl restart ${APP_NAME}                      ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}    状态:   sudo systemctl status ${APP_NAME}                       ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}    日志:   sudo journalctl -u ${APP_NAME} -f                       ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}    更新:   sudo ${0} update                                      ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}║${NC}                                                                    ${GREEN}║${NC}" | tee -a "$LOG_FILE"
    echo -e "${GREEN}╚════════════════════════════════════════════════════════════════════╝${NC}" | tee -a "$LOG_FILE"
    echo ""
}

# ============================================================================
#  主命令
# ============================================================================

do_deploy() {
    DEPLOY_START_TIME=${SECONDS}
    log_step "开始部署 CS2 洞察智能体"
    log_info "部署日志文件: ${LOG_FILE}"

    check_root
    detect_os
    detect_cs2
    detect_recording_deps

    case "${OS_ID}" in
        debian|ubuntu|linuxmint|pop)
            install_system_deps_debian
            ;;
        rhel|centos|fedora|amzn|rocky|alma)
            install_system_deps_rhel
            ;;
        *)
            log_warn "未识别的操作系统 ${OS_ID}，尝试 Debian 方式"
            install_system_deps_debian
            ;;
    esac

    detect_recording_deps
    install_nodejs
    setup_app_user
    deploy_code
    setup_backend
    build_frontend
    create_config
    create_systemd_service
    configure_nginx
    configure_firewall
    start_services
    health_check
    show_summary
}

do_update() {
    log_step "更新 CS2 洞察智能体"
    check_root

    if [[ ! -d "${APP_DIR}" ]]; then
        log_error "未检测到安装目录 ${APP_DIR}，请先执行 deploy"
        exit 1
    fi

    systemctl stop ${APP_NAME}.service >> "$LOG_FILE" 2>&1 || true

    deploy_code
    setup_backend
    build_frontend

    systemctl start ${APP_NAME}.service >> "$LOG_FILE" 2>&1
    sleep 3

    if systemctl is-active --quiet ${APP_NAME}.service; then
        log_ok "更新完成，服务已重启"
    else
        log_error "服务启动失败"
        journalctl -u ${APP_NAME}.service --no-pager -n 20
        exit 1
    fi
    health_check
}

do_restart() {
    log_step "重启服务"
    check_root
    systemctl restart ${APP_NAME}.service >> "$LOG_FILE" 2>&1
    sleep 2
    if systemctl is-active --quiet ${APP_NAME}.service; then
        log_ok "服务已重启"
    else
        log_error "服务重启失败"
        journalctl -u ${APP_NAME}.service --no-pager -n 20
        exit 1
    fi
}

do_stop() {
    log_step "停止服务"
    check_root
    systemctl stop ${APP_NAME}.service >> "$LOG_FILE" 2>&1 || true
    log_ok "服务已停止"
}

do_uninstall() {
    log_step "卸载 CS2 洞察智能体"
    check_root

    systemctl stop ${APP_NAME}.service 2>/dev/null || true
    systemctl stop ${APP_NAME}-xvfb.service 2>/dev/null || true
    systemctl disable ${APP_NAME}.service 2>/dev/null || true
    systemctl disable ${APP_NAME}-xvfb.service 2>/dev/null || true
    rm -f /etc/systemd/system/${APP_NAME}.service
    rm -f /etc/systemd/system/${APP_NAME}-xvfb.service
    systemctl daemon-reload

    rm -f /etc/nginx/sites-enabled/${APP_NAME}
    rm -f /etc/nginx/sites-available/${APP_NAME}
    nginx -t 2>/dev/null && systemctl reload nginx 2>/dev/null || true

    echo -e "${YELLOW}是否删除项目目录 ${APP_DIR}？[y/N]${NC} "
    read -r confirm
    if [[ "${confirm}" =~ ^[Yy]$ ]]; then
        rm -rf "${APP_DIR}"
        log_ok "项目目录已删除"
    fi

    echo -e "${YELLOW}是否删除用户 ${APP_USER}？[y/N]${NC} "
    read -r confirm
    if [[ "${confirm}" =~ ^[Yy]$ ]]; then
        userdel -r "${APP_USER}" 2>/dev/null || true
        log_ok "用户已删除"
    fi
    log_ok "卸载完成"
}

do_status() {
    echo ""
    if systemctl is-active --quiet ${APP_NAME}.service 2>/dev/null; then
        log_ok "服务运行中"
        systemctl status ${APP_NAME}.service --no-pager 2>/dev/null
    else
        log_error "服务未运行"
        systemctl status ${APP_NAME}.service --no-pager 2>/dev/null || true
    fi
    echo ""
    PUBLIC_IP=$(curl -s --max-time 5 ifconfig.me 2>/dev/null || echo "<公网IP>")
    log_info "访问地址: http://${PUBLIC_IP}"
    if curl -sf -o /dev/null "http://127.0.0.1:${APP_PORT}/api/demos" 2>/dev/null; then
        log_ok "API 响应正常"
    else
        log_warn "API 未响应"
    fi
}

do_logs() {
    journalctl -u ${APP_NAME}.service -f --no-pager -n 100
}

do_backup() {
    log_step "备份项目数据"
    local backup_name="${APP_NAME}-backup-$(date +%Y%m%d-%H%M%S)"
    local backup_path="/tmp/${backup_name}"

    mkdir -p "${backup_path}"
    [[ -f "${APP_DIR}/cs2-insight.config.json" ]] && cp "${APP_DIR}/cs2-insight.config.json" "${backup_path}/"
    [[ -f "${APP_DIR}/backend/cs2-insight.db" ]] && cp "${APP_DIR}/backend/cs2-insight.db" "${backup_path}/"
    [[ -d "${APP_DIR}/logs" ]] && cp -r "${APP_DIR}/logs" "${backup_path}/"

    tar -czf "/tmp/${backup_name}.tar.gz" -C /tmp "${backup_name}" 2>/dev/null
    rm -rf "${backup_path}"

    log_ok "备份完成: /tmp/${backup_name}.tar.gz"
}

show_help() {
    echo ""
    echo -e "${BOLD}${CYAN}CS2 洞察智能体 — 一键自动化部署脚本${NC}"
    echo ""
    echo -e "${BOLD}用法:${NC} sudo $0 <命令>"
    echo ""
    echo -e "${BOLD}命令:${NC}"
    echo "  deploy     完整部署（默认）"
    echo "  update     更新代码并重启"
    echo "  restart    重启服务"
    echo "  stop       停止服务"
    echo "  status     查看服务状态"
    echo "  logs       实时查看日志"
    echo "  backup     备份配置与数据库"
    echo "  uninstall  卸载服务"
    echo "  help       显示帮助"
    echo ""
    echo -e "${BOLD}环境变量:${NC}"
    echo "  CS2_INSIGHT_PORT            后端端口 (默认: 8000)"
    echo "  CS2_INSIGHT_HOST            监听地址 (默认: 0.0.0.0)"
    echo "  CS2_INSIGHT_NGINX_PORT      Nginx 端口 (默认: 80)"
    echo "  CS2_INSIGHT_USER            运行用户 (默认: cs2insight)"
    echo "  CS2_INSIGHT_REPO_URL        Git 仓库 (可选)"
    echo "  CS2_INSIGHT_BRANCH          Git 分支 (默认: main)"
    echo "  CS2_INSIGHT_WITH_RECORDING  录制依赖: auto/yes/no (默认: auto)"
    echo ""
    echo -e "${BOLD}示例:${NC}"
    echo "  sudo $0 deploy"
    echo "  sudo CS2_INSIGHT_WITH_RECORDING=no $0 deploy"
    echo "  sudo $0 update"
    echo "  sudo $0 backup"
    echo ""
}

COMMAND="${1:-deploy}"

case "${COMMAND}" in
    deploy)  do_deploy ;;
    update)  do_update ;;
    restart) do_restart ;;
    stop)    do_stop ;;
    uninstall) do_uninstall ;;
    status)  do_status ;;
    logs)    do_logs ;;
    backup)  do_backup ;;
    help|--help|-h) show_help ;;
    *)
        log_error "未知命令: ${COMMAND}"
        show_help
        exit 1
        ;;
esac
