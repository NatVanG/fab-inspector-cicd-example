set -euo pipefail

VERSION="$REQUESTED_VERSION"
if [ "$VERSION" = "latest" ]; then
  VERSION="$(curl -fsSL https://api.github.com/repos/NatVanG/fab-inspector/releases/latest | grep '"tag_name"' | sed -E 's/.*"([^"]+)".*/\1/')"
fi

if [ "$(uname -m)" = "arm64" ]; then
  PLATFORM="osx-arm64"
else
  PLATFORM="osx-x64"
fi

curl -fL \
  "https://github.com/NatVanG/fab-inspector/releases/download/${VERSION}/${PLATFORM}-FabInspCLI.zip" \
  -o FabInspCLI.zip
unzip -o FabInspCLI.zip -d fab-inspector-cli

FAB_INSP_BIN="$(find fab-inspector-cli -type f \( -name fab-inspector -o -name FabInspCLI \) | head -n 1)"
if [ -z "$FAB_INSP_BIN" ]; then
  echo "Fab Inspector executable not found after unzip. ZIP contents:"
  unzip -l FabInspCLI.zip || true
  exit 1
fi

BIN_DIR="$RUNNER_TEMP/fab-inspector-cli-bin"
mkdir -p "$BIN_DIR"
cp -R "$(dirname "$FAB_INSP_BIN")/." "$BIN_DIR/"
chmod +x "$BIN_DIR/$(basename "$FAB_INSP_BIN")"
echo "$BIN_DIR" >> "$GITHUB_PATH"
