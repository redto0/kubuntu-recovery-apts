#!/bin/bash
#
# Installs the ROS 2 distro that matches this machine's Ubuntu release.
#
# Usage: ./install_ros2.sh [target_dir] [distro] [variant]
#   target_dir  where install_ros2.log is written   (default: .)
#   distro      auto, humble, jazzy, lyrical, ...   (default: auto)
#   variant     desktop, desktop-full, ros-base     (default: desktop)

set -uo pipefail

TARGET_DIR="${1:-.}"
DISTRO="${2:-auto}"
VARIANT="${3:-desktop}"

mkdir -p "$TARGET_DIR" || exit 1
LOG_FILE="$TARGET_DIR/install_ros2.log"

log()  { echo "$1"; echo "$1" >> "$LOG_FILE"; }
fail() { log "FAILURE: $1" >&2; exit 1; }

# Use sudo only when not already root (e.g. in a container)
SUDO=""
[ "$(id -u)" -eq 0 ] || SUDO="sudo"

echo "--- ROS 2 Install Run $(date) ---" >> "$LOG_FILE" || exit 1

# 1. Detect the Ubuntu release and pick the matching ROS 2 distro
[ -r /etc/os-release ] || fail "/etc/os-release not found"
# UBUNTU_CODENAME is also set on Ubuntu derivatives such as Mint and Pop!_OS
CODENAME="$(. /etc/os-release && echo "${UBUNTU_CODENAME:-}")"
[ -n "$CODENAME" ] || fail "This system is not Ubuntu-based"

if [ "$DISTRO" = "auto" ]; then
    # The LTS distro for each Ubuntu LTS. Add new releases here.
    case "$CODENAME" in
        jammy)    DISTRO="humble"  ;;  # 22.04
        noble)    DISTRO="jazzy"   ;;  # 24.04
        resolute) DISTRO="lyrical" ;;  # 26.04
        *) fail "No ROS 2 distro mapped to Ubuntu '$CODENAME'. Pass one as the second argument to override." ;;
    esac
fi

PACKAGE="ros-$DISTRO-$VARIANT"
SETUP_FILE="/opt/ros/$DISTRO/setup.bash"
log "Ubuntu '$CODENAME' -> $PACKAGE"

# 2. Install, unless it is already there
if dpkg-query -W -f='${Status}' "$PACKAGE" 2>/dev/null | grep -q "install ok installed"; then
    log "SKIPPED: $PACKAGE (Already Installed)"
else
    $SUDO apt-get update || fail "apt-get update failed"
    $SUDO apt-get install -y software-properties-common curl ca-certificates \
        || fail "Could not install prerequisites"
    $SUDO add-apt-repository -y universe || fail "Could not enable universe"

    # ros2-apt-source supplies the repo and its key, and keeps the key up to date
    if ! dpkg-query -W -f='${Status}' ros2-apt-source 2>/dev/null | grep -q "install ok installed"; then
        RELEASES="https://github.com/ros-infrastructure/ros-apt-source/releases"
        # /latest redirects to /tag/<version>
        LATEST_URL="$(curl -fsSL -o /dev/null -w '%{url_effective}' "$RELEASES/latest")" \
            || fail "Could not look up the latest ros2-apt-source"
        VERSION="${LATEST_URL##*/}"

        TMP_DIR="$(mktemp -d)" || fail "Could not create a temp directory"
        trap 'rm -rf "$TMP_DIR"' EXIT
        curl -fsSL -o "$TMP_DIR/ros2-apt-source.deb" \
            "$RELEASES/download/$VERSION/ros2-apt-source_${VERSION}.${CODENAME}_all.deb" \
            || fail "No ros2-apt-source $VERSION download for Ubuntu '$CODENAME'"

        # A manually added ros2.list would conflict with the packaged source
        OLD_LIST="/etc/apt/sources.list.d/ros2.list"
        if [ -f "$OLD_LIST" ]; then
            log "Disabling old $OLD_LIST (kept as ros2.list.disabled)"
            $SUDO mv "$OLD_LIST" "$OLD_LIST.disabled" || fail "Could not disable $OLD_LIST"
        fi
        $SUDO dpkg -i "$TMP_DIR/ros2-apt-source.deb" || fail "Could not install ros2-apt-source"
    fi

    $SUDO apt-get update || fail "apt-get update failed after adding the ROS 2 repo"
    apt-cache show "$PACKAGE" > /dev/null 2>&1 \
        || fail "$PACKAGE is not available for Ubuntu '$CODENAME' ($(dpkg --print-architecture))"

    $SUDO apt-get install -y "$PACKAGE" || fail "$PACKAGE failed to install"
    log "SUCCESS: $PACKAGE Installed"
fi

# 3. Source it from ~/.bashrc
BASHRC="$HOME/.bashrc"
if grep -qsF "source $SETUP_FILE" "$BASHRC"; then
    :
elif grep -qsE '^[[:space:]]*(source|\.) /opt/ros/[a-z]+/setup\.bash' "$BASHRC"; then
    # Sourcing two distros in one shell breaks both
    log "WARNING: $BASHRC already sources another ROS distro. To switch, change that line to: source $SETUP_FILE"
else
    echo "source $SETUP_FILE" >> "$BASHRC"
    log "Added ROS 2 $DISTRO to $BASHRC"
fi

echo "ROS 2 $DISTRO setup complete. Open a new terminal or run: source $SETUP_FILE"
