#!/usr/bin/env bash
# Registers this Mac as the self-hosted GitHub Actions runner for Opperiesen/relic.
# - creates a hidden, standard (non-admin) macOS user "relic-ci" that owns and runs the runner
# - installs the runner in /Users/relic-ci/actions-runner with the label "relic"
# - starts it at boot as a LaunchDaemon running as relic-ci (no login needed)
# Run from your own account (needs `gh` signed in, and your admin password for sudo).
# Build tools (Xcode, cmake, ninja, boost, openssl@3, xcodegen) come from your /opt/homebrew.
set -euo pipefail

REPO="Opperiesen/relic"
CI_USER="relic-ci"
RUNNER_VERSION="2.338.2"
RUNNER_SHA256="25a065af409ffa317ab4d5a3b614dd15fc9c40f2172bc1b35a1b1258e919a388"
HOME_DIR="/Users/$CI_USER"
RUNNER_DIR="$HOME_DIR/actions-runner"
PLIST="/Library/LaunchDaemons/io.github.opperiesen.relic-ci.plist"

for tool in cmake ninja xcodegen; do
  command -v "$tool" >/dev/null || { echo "Missing $tool: brew install cmake ninja boost openssl@3 xcodegen"; exit 1; }
done

# Registration token (valid 1 h), fetched with your gh session; never printed.
TOKEN="$(gh api -X POST "repos/$REPO/actions/runners/registration-token" -q .token)"

sudo -v

if ! id "$CI_USER" >/dev/null 2>&1; then
  echo "Creating user $CI_USER..."
  # Random password nobody knows: the account is only used by the LaunchDaemon.
  sudo sysadminctl -addUser "$CI_USER" -fullName "Relic CI" -home "$HOME_DIR" \
    -password "$(openssl rand -base64 32)" 2>/dev/null
  sudo createhomedir -c -u "$CI_USER" >/dev/null
  sudo dscl . create "/Users/$CI_USER" IsHidden 1
fi

if [ ! -x "$RUNNER_DIR/config.sh" ]; then
  echo "Installing runner $RUNNER_VERSION..."
  TMP="$(mktemp -d)"
  curl -fsSL -o "$TMP/runner.tgz" \
    "https://github.com/actions/runner/releases/download/v$RUNNER_VERSION/actions-runner-osx-arm64-$RUNNER_VERSION.tar.gz"
  echo "$RUNNER_SHA256  $TMP/runner.tgz" | shasum -a 256 -c -
  # Extract as root ($TMP's parents are private to you), then hand it to $CI_USER.
  sudo mkdir -p "$RUNNER_DIR"
  sudo tar xzf "$TMP/runner.tgz" -C "$RUNNER_DIR"
  sudo chown -R "$CI_USER:staff" "$RUNNER_DIR"
  rm -rf "$TMP"
fi

echo "Registering with $REPO..."
sudo -u "$CI_USER" -H bash -c "cd '$RUNNER_DIR' && ./config.sh --unattended --replace \
  --url 'https://github.com/$REPO' --token '$TOKEN' \
  --name '$(scutil --get LocalHostName)-relic' --labels relic --work _work"

# PATH for jobs: Homebrew tools and Xcode's toolchain.
sudo -u "$CI_USER" bash -c "printf 'PATH=/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin\nLANG=en_US.UTF-8\n' > '$RUNNER_DIR/.env'"

echo "Installing LaunchDaemon..."
sudo tee "$PLIST" >/dev/null <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>io.github.opperiesen.relic-ci</string>
  <key>UserName</key><string>$CI_USER</string>
  <key>WorkingDirectory</key><string>$RUNNER_DIR</string>
  <key>ProgramArguments</key><array><string>$RUNNER_DIR/run.sh</string></array>
  <key>EnvironmentVariables</key><dict><key>HOME</key><string>$HOME_DIR</string></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$RUNNER_DIR/runner.log</string>
  <key>StandardErrorPath</key><string>$RUNNER_DIR/runner.log</string>
</dict>
</plist>
PLIST
sudo launchctl bootout system "$PLIST" 2>/dev/null || true
sudo launchctl bootstrap system "$PLIST"

echo "Done. Runner status: gh api repos/$REPO/actions/runners -q '.runners[] | \"\\(.name) \\(.status)\"'"
echo "Uninstall: sudo launchctl bootout system $PLIST && sudo rm $PLIST && sudo sysadminctl -deleteUser $CI_USER"
