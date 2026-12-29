#!/bin/sh
# GNOME on Wayland looks up the running app by its GTK application ID.
set -eu
app=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)
case "$(uname -m)" in
  x86_64) arch=x64 ;;
  aarch64) arch=arm64 ;;
  *) echo "Unsupported Flutter Linux architecture" >&2; exit 1 ;;
esac
id=sk.minimeteo.mini_meteo
dir=${XDG_DATA_HOME:-"$HOME/.local/share"}/applications
entry=$dir/$id.desktop
if [ -e "$entry" ] && ! grep -qx 'X-MiniMeteo-Debug=true' "$entry"; then
  echo "Existing desktop entry left unchanged: $entry" >&2
  exit 1
fi
mkdir -p "$dir"
cat > "$entry" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Mini Meteo
Exec="$app/build/linux/$arch/debug/bundle/mini_meteo"
Icon=$app/assets/mini_meteo.png
StartupWMClass=$id
NoDisplay=true
X-MiniMeteo-Debug=true
DESKTOP
