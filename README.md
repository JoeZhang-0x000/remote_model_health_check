# Remote Model Health Check

一个轻量的原生 macOS 菜单栏工具，用于监控远程模型/API 服务，并可通过受限 SSH 命令启动或停止远程 Docker Compose 服务。

## 功能

- 自定义 HTTP/HTTPS 健康检查的 IP（或域名）、端口和路径
- 15 秒、30 秒、1 分钟、5 分钟或 15 分钟检查间隔
- 菜单栏立即检查、打开服务和查看日志
- 连续两次失败后发送 macOS 系统通知，恢复时再次通知
- 可选的远程 `start`、`stop`、`status` 控制
- 可由托盘程序启动 SSH 隧道、断线自动重连并支持手动重连
- 主动停止后暂停故障告警，重新启动后自动恢复监控
- 使用 LaunchAgent 随 macOS 登录自动启动
- `.env` 配置不会被 Git 跟踪

健康接口当前要求返回 HTTP 200 和下面的 JSON：

```json
{"status":"ok"}
```

## 系统要求

- macOS 13 或更高版本（Apple Silicon）
- Xcode Command Line Tools
- 可选：一台可通过 SSH 访问、运行 Docker Compose 的服务器

## 配置

复制配置模板：

```bash
cp .env.example .env
```

编辑 `.env`：

```dotenv
SERVICE_NAME=My Remote Service
HEALTH_SCHEME=http
HEALTH_HOST=127.0.0.1
HEALTH_PORT=8080
HEALTH_PATH=/health
DASHBOARD_PATH=/

# 可选：由托盘程序管理 SSH 隧道。
TUNNEL_ENABLED=false
TUNNEL_LOCAL_HOST=127.0.0.1
TUNNEL_LOCAL_PORT=8080
TUNNEL_REMOTE_HOST=127.0.0.1
TUNNEL_REMOTE_PORT=8080
TUNNEL_SSH_HOST=203.0.113.10
TUNNEL_SSH_PORT=22
TUNNEL_SSH_USER=root
TUNNEL_KEY_PATH=~/.ssh/remote_model_health_check_tunnel
TUNNEL_CONTROL_PATH=~/.ssh/remote_model_health_check_8080.sock

# 远程启停是可选功能；不需要时将下面两项留空。
REMOTE_SSH_HOST=203.0.113.10
REMOTE_SSH_PORT=22
REMOTE_SSH_USER=root
CONTROL_KEY_PATH=~/.ssh/remote_model_health_check
```

如果服务通过 SSH 隧道访问，把 `HEALTH_HOST` 和 `HEALTH_PORT` 设置为隧道的本地监听地址；如果服务允许直接访问，也可以填写公网 IP/域名和实际端口。

启用 `TUNNEL_ENABLED=true` 后，托盘程序会在启动时执行等价于下面的转发：

```text
TUNNEL_LOCAL_HOST:TUNNEL_LOCAL_PORT
    → TUNNEL_SSH_HOST
    → TUNNEL_REMOTE_HOST:TUNNEL_REMOTE_PORT
```

隧道进程意外退出时会在 5 秒后自动重启。菜单会显示隧道状态，并提供“重新连接 SSH 隧道”。固定的 `TUNNEL_CONTROL_PATH` 用于在托盘被系统强制重启后关闭遗留隧道并重新接管端口。此模式下无需再为隧道单独创建 LaunchAgent。

程序按以下顺序查找配置：

1. `REMOTE_MODEL_HEALTH_CHECK_ENV` 指定的文件
2. `.app` 所在目录的 `.env`
3. 当前工作目录的 `.env`
4. `~/.config/remote_model_health_check/.env`

进程环境变量会覆盖文件中的同名配置。

## 构建与安装

```bash
chmod +x scripts/build.sh scripts/install.sh server/docker-compose-control
./scripts/build.sh
./scripts/install.sh
```

默认安装位置：

- App：`~/Applications/RemoteModelHealthCheck.app`
- 配置：`~/.config/remote_model_health_check/.env`
- LaunchAgent：`~/Library/LaunchAgents/io.github.remote-model-health-check.plist`
- 日志：`~/Library/Logs/RemoteModelHealthCheck.log`

可以用环境变量修改安装目录：

```bash
INSTALL_DIR=/path/to/apps CONFIG_DIR=/path/to/config ./scripts/install.sh
```

## 安全的远程启停（可选）

不要让菜单栏程序使用可以执行任意命令的 SSH 密钥。建议创建独立密钥，并在服务器的 `authorized_keys` 中用强制命令限制它。

1. 将 `server/docker-compose-control` 复制到服务器的 `/usr/local/sbin/docker-compose-control`。
2. 修改脚本中的 `/opt/your-compose-project`，指向你的 `compose.yaml` 所在目录。
3. 创建独立客户端密钥：

```bash
ssh-keygen -t ed25519 -f ~/.ssh/remote_model_health_check -C remote-model-health-check
```

4. 把公钥添加到服务器 `~/.ssh/authorized_keys`，在公钥前添加：

```text
restrict,command="/usr/local/sbin/docker-compose-control"
```

最终一行类似：

```text
restrict,command="/usr/local/sbin/docker-compose-control" ssh-ed25519 AAAA... remote-model-health-check
```

这样该密钥只能请求 `start`、`stop` 或 `status`，不能获得远程 shell。服务器端脚本会对当前 Compose 项目的所有服务执行操作。

## 仅健康检查模式

如果不需要远程启停，将 `REMOTE_SSH_HOST` 或 `CONTROL_KEY_PATH` 留空。菜单中的启停选项会自动禁用，健康检查和通知仍正常工作。

## 开源许可

[MIT](LICENSE)
