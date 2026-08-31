#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
install_dir="${INSTALL_DIR:-$HOME/Applications}"
config_dir="${CONFIG_DIR:-$HOME/.config/remote_model_health_check}"
launch_agents_dir="$HOME/Library/LaunchAgents"
logs_dir="$HOME/Library/Logs"
app_name="RemoteModelHealthCheck.app"
app_path="$install_dir/$app_name"
label="io.github.remote-model-health-check"
plist_path="$launch_agents_dir/$label.plist"

if [[ ! -d "$project_dir/build/$app_name" ]]; then
    "$project_dir/scripts/build.sh"
fi

mkdir -p "$install_dir" "$config_dir" "$launch_agents_dir" "$logs_dir"
ditto "$project_dir/build/$app_name" "$app_path"

if [[ ! -f "$config_dir/.env" ]]; then
    cp "$project_dir/.env.example" "$config_dir/.env"
    chmod 600 "$config_dir/.env"
    echo "Created $config_dir/.env — edit it before relying on the monitor."
fi

sed \
    -e "s|__APP_EXECUTABLE__|$app_path/Contents/MacOS/RemoteModelHealthCheck|g" \
    -e "s|__LAUNCH_LOG__|$logs_dir/RemoteModelHealthCheck-launch.log|g" \
    "$project_dir/launchd/$label.plist.template" > "$plist_path"
chmod 600 "$plist_path"

launchctl unload "$plist_path" >/dev/null 2>&1 || true
launchctl load -w "$plist_path"

echo "Installed $app_path"
echo "Configuration: $config_dir/.env"
