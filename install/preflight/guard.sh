#!/usr/bin/env bash
#
# Preflight guard checks for Omarchy installer
#
# Purpose:
#  - Provide a clear set of preflight checks that help the user determine whether
#    the current host is a suitable environment to install Omarchy.
#  - Be helpful: explain reasons for failing checks and offer an interactive
#    confirmation (when possible) to continue at user's own risk.
#  - Merge behavior from both the mac-specific HEAD branch and upstream/dev:
#    accept aarch64 (Apple Silicon) and x86_64 (Intel/AMD), require limine
#    only on x86_64, and keep thorough, informative diagnostics.
#
# Behavior:
#  - On any check failure the script calls `abort` which prints a clear message
#    and asks the user whether to continue (interactive). In non-interactive
#    environments the script will exit with non-zero status on failures.
#
set -euo pipefail

###############################################################################
# Helpers
###############################################################################
_info()  { printf '\033[1;34m[INFO]\033[0m %s\n' "$*"; }
_warn()  { printf '\033[1;33m[WARN]\033[0m %s\n' "$*"; }
_error() { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*"; }

# Interactive confirmation helper:
# - Prefer 'gum' if available (nice UI).
# - If 'gum' missing but terminal is interactive, use plain read prompt.
# - If non-interactive, return non-zero so callers can abort.
_confirm_proceed() {
  local prompt="${1:-Proceed anyway? (Not recommended.)}"
  # Use gum for a nicer confirmation UI if present.
  if command -v gum >/dev/null 2>&1 && [ -t 1 ]; then
    if gum confirm "$prompt"; then
      return 0
    else
      return 1
    fi
  fi

  # Fallback to simple read-based confirmation if interactive terminal present.
  if [ -t 1 ]; then
    printf "%s [y/N]: " "$prompt"
    read -r ans
    case "${ans:-}" in
      [Yy]|[Yy][Ee][Ss]) return 0 ;;
      *) return 1 ;;
    esac
  fi

  # Non-interactive environment: cannot confirm.
  return 1
}

# Abort helper: prints the reason and offers an interactive opt-in to proceed.
# If the user does not confirm (or no interactive confirmation is possible) the script exits 1.
abort() {
  local reason="$1"
  _error "Requirement not met: $reason"
  echo

  # Provide guidance for support channels and a note about proceeding interactively
  _warn "This check is designed to avoid unsupported or risky installs."
  echo

  # Attempt an interactive confirmation (gum or read). If that fails, abort.
  if _confirm_proceed "Proceed anyway? (Not recommended. You may encounter issues and support may not be available.)"; then
    _warn "Continuing at your own risk..."
    return 0
  fi

  _error "Installation aborted. Please address the requirement above and retry."
  _error "If you need help, contact the Omarchy maintainers (e.g. @tiredkebab on X)."
  exit 1
}

###############################################################################
# Begin checks
###############################################################################
_info "Running Omarchy preflight checks..."

# 1) Must be an Arch derivative base system: quick file-based check.
if [[ ! -f /etc/arch-release ]]; then
  abort "Vanilla Arch (install on official Arch Linux only)"
fi

# 2) Detect known Arch derivatives and refuse (or request explicit consent).
#    This helps avoid tricky, unsupported distributions with altered packaging.
DERIVATIVE_MARKERS=(
  /etc/cachyos-release
  /etc/eos-release
  /etc/garuda-release
  /etc/manjaro-release
  /etc/endeavouros-release
  /etc/archcraft-release
  /etc/arch-install-release
)
for marker in "${DERIVATIVE_MARKERS[@]}"; do
  if [[ -f "$marker" ]]; then
    abort "Vanilla Arch (derivative detected: $(basename "$marker"))"
  fi
done

# 3) Must not be running as root; the installer / helpers expect a regular user context.
if [ "${EUID:-0}" -eq 0 ]; then
  abort "Running as root (run as a regular user, not root)"
fi

# 4) Architecture check: Omarchy supports x86_64 (mainline) and aarch64 (mac fork).
ARCH="$(uname -m || echo unknown)"
if [[ "$ARCH" != "x86_64" && "$ARCH" != "aarch64" ]]; then
  abort "x86_64 or ARM64 (aarch64) CPU required (detected: $ARCH)"
fi

# 5) On x86_64 we expect limine/UKI support for snapshot/boot integration (upstream).
#    On aarch64 (mac fork) limine is not required — skip that requirement there.
if [[ "$ARCH" == "x86_64" ]]; then
  if ! command -v limine >/dev/null 2>&1; then
    abort "Limine bootloader is required on x86_64 systems (limine not found)"
  fi

  # 6) Ensure Secure Boot is disabled (if we can detect it). If we detect 'enabled' abort.
  secure_boot_enabled=false
  if command -v mokutil >/dev/null 2>&1; then
    if mokutil --sb-state 2>/dev/null | grep -qi 'enabled'; then
      secure_boot_enabled=true
    fi
  elif command -v bootctl >/dev/null 2>&1; then
    if bootctl status 2>/dev/null | grep -qi 'Secure Boot: enabled'; then
      secure_boot_enabled=true
    fi
  else
    _warn "Secure Boot detection helper (mokutil/bootctl) not found. Cannot determine Secure Boot state."
  fi

  if [[ "$secure_boot_enabled" == "true" ]]; then
    abort "Secure Boot must be disabled to proceed with installation"
  fi
fi

# 7) Refuse if a full desktop environment is already installed (we require a fresh install).
#    Checks are best-effort; presence of gnome-shell / plasma-desktop indicates a pre-existing DE.
if command -v pacman >/dev/null 2>&1; then
  if pacman -Qe gnome-shell &>/dev/null; then
    abort "Gnome is already installed. Omarchy requires a fresh, vanilla Arch install."
  fi
  if pacman -Qe plasma-desktop &>/dev/null; then
    abort "KDE Plasma is already installed. Omarchy requires a fresh, vanilla Arch install."
  fi
else
  _warn "pacman not found: skipping checks for preinstalled desktop environments."
fi

# 8) Filesystem recommendation: Omarchy's tooling expects a BTRFS root (for snapshots).
#    If the root is not BTRFS we abort. (This is an intentional installer constraint.)
ROOT_FSTYPE="$(findmnt -n -o FSTYPE / 2>/dev/null || true)"
if [[ -z "$ROOT_FSTYPE" || "$ROOT_FSTYPE" != "btrfs" ]]; then
  abort "Btrfs root filesystem required (detected: ${ROOT_FSTYPE:-unknown})"
fi

# 9) Optional: check for common helper programs used later during install and warn if missing.
#    Do not fail the preflight here; warn instead and let the install scripts handle exact dependencies.
_for_missing() {
  local cmd="$1" pkg="$2"
  if ! command -v "$cmd" >/dev/null 2>&1; then
    _warn "Helper '$cmd' is not available. The installer may attempt to install '$pkg' later or require manual steps."
  fi
}

_for_missing gum gum
_for_missing gtk-launch xdg-utils
_for_missing limine limine

# Final summary
_info "All preflight guards passed (or user accepted continuing)."
echo "Guards: OK"

# End of guard script
exit 0
