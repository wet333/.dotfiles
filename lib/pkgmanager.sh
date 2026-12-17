#!/usr/bin/env bash
#
# lib/pkgmanager.sh - Package-manager abstraction (dnf / apt). Sourced, not executed.
# Depends on lib/common.sh (logging) and PKG_MGR from detect_os() (call detect_os first).

# Seconds to wait for another process (PackageKit, unattended-upgrades...) to release the apt locks.
APT_LOCK_TIMEOUT="${APT_LOCK_TIMEOUT:-300}"

# --- apt internals -----------------------------------------------------------

# Wait until no other process holds an apt/dpkg lock, or APT_LOCK_TIMEOUT runs out.
# Needed for the lists lock taken by `apt-get update`, which apt's own DPkg::Lock::Timeout does not cover.
# Usage: apt_wait_lock
apt_wait_lock() {
    local waited=0
    have fuser || return 0
    while sudo fuser /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock /var/lib/apt/lists/lock >/dev/null 2>&1; do
        if [ "$waited" -ge "$APT_LOCK_TIMEOUT" ]; then
            warning "apt is still locked after ${APT_LOCK_TIMEOUT}s; trying anyway."
            return 0
        fi
        if [ "$waited" -eq 0 ]; then
            info "Another process holds the apt lock (e.g. PackageKit); waiting..."
        fi
        sleep 3
        waited=$((waited + 3))
    done
}

# Run `sudo apt-get` once the locks are free; DPkg::Lock::Timeout covers a process grabbing dpkg's lock in between.
# Usage: apt_get <args...> | Example: apt_get install -y git
apt_get() {
    apt_wait_lock
    sudo apt-get -o DPkg::Lock::Timeout="$APT_LOCK_TIMEOUT" "$@"
}

# --- Public API --------------------------------------------------------------

# Refresh the package manager's metadata/indexes.
# Usage: pkg_update
pkg_update() {
    case "$PKG_MGR" in
        dnf) sudo dnf -y makecache ;;
        apt) apt_get update -y ;;
        *)   error "pkg_update: unsupported PKG_MGR: '$PKG_MGR'"; return 1 ;;
    esac
}

# Upgrade all installed packages (non-interactive).
# apt uses full-upgrade, like `dnf upgrade`: plain `upgrade` never installs new packages, so it holds back
# new kernels while still upgrading the DKMS drivers built for them (on Pop!_OS, system76-dkms then fails to build).
# Usage: pkg_upgrade
pkg_upgrade() {
    case "$PKG_MGR" in
        dnf) sudo dnf -y upgrade ;;
        apt) apt_get -y full-upgrade ;;
        *)   error "pkg_upgrade: unsupported PKG_MGR: '$PKG_MGR'"; return 1 ;;
    esac
}

# Install packages non-interactively.
# Usage: pkg_install <pkgs...> | Example: pkg_install git curl
pkg_install() {
    [ "$#" -gt 0 ] || { warning "pkg_install: no packages given"; return 0; }
    case "$PKG_MGR" in
        dnf) sudo dnf install -y "$@" ;;
        apt) apt_get install -y "$@" ;;
        *)   error "pkg_install: unsupported PKG_MGR: '$PKG_MGR'"; return 1 ;;
    esac
}

# Test whether a package is installed (for idempotency).
# Usage: pkg_installed <pkg> | Example: pkg_installed docker-ce
pkg_installed() {
    local pkg="$1"
    case "$PKG_MGR" in
        dnf) rpm -q "$pkg" >/dev/null 2>&1 ;;
        apt) dpkg -s "$pkg" >/dev/null 2>&1 ;;
        *)   return 1 ;;
    esac
}
