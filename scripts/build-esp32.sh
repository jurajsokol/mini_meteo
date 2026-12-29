#!/usr/bin/env bash
# Keep ESP-IDF build paths free of spaces even when the checkout contains them.
set -eu
cd "$(dirname "$0")/../firmware"
base=${METEO_BUILD_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/mini-meteo}
if [[ -f "$base/export-esp.sh" ]]; then
    export CARGO_HOME="$base/cargo" RUSTUP_HOME="$base/rustup"
    export PATH="$CARGO_HOME/bin:$base/bin:$PATH"
    source "$base/export-esp.sh"
fi
if [[ -d "$base/esp-idf" ]]; then
    export IDF_PATH="$base/esp-idf"
fi
export CARGO_TARGET_DIR="$base/target"
export ESP_IDF_TOOLS_INSTALL_DIR="custom:$base/tools"
mkdir -p "$base/config"
export ESP_IDF_SDKCONFIG_DEFAULTS="$base/config/sdkconfig.defaults"
cp -u partitions.csv "$base/config/"
{
    cat sdkconfig.defaults
    printf 'CONFIG_PARTITION_TABLE_CUSTOM_FILENAME="%s/config/partitions.csv"\n' "$base"
} > "$base/config/defaults.new"
if ! cmp -s "$base/config/defaults.new" "$ESP_IDF_SDKCONFIG_DEFAULTS"; then
    mv "$base/config/defaults.new" "$ESP_IDF_SDKCONFIG_DEFAULTS"
fi
cargo +esp "${1:-build}" --locked -Zbuild-std=std,panic_abort \
    --target xtensa-esp32s3-espidf -p meteo-device --release "${@:2}"
