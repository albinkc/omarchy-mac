#!/usr/bin/env bash
#
# Hyprland launched via UWSM and login directly as user, rely on disk encryption + hyprlock for security
#
# PLYMOUTH SETUP
#
# Purpose:
#  - Ensure the Plymouth infrastructure is present (best-effort).
#  - Set the default Plymouth theme to "omarchy" (idempotent).
#  - Regenerate the initramfs (mkinitcpio / update-initramfs) so the theme is embedded in the boot image.
#
# Notes:
#  - This script is intentionally conservative: it attempts operations but does not abort the whole
#    installer on minor failures. It prints helpful diagnostics so the user or the install harness can
#    take corrective action if needed.
#
set -euo pipefail

info()  { printf '%s\n' "[plymouth] $*"; }
warn()  { printf '%s\n' "[plymouth][WARN] $*" >&2; }
error() { printf '%s\n' "[plymouth][ERROR] $*" >&2; }

# Helper: are we running on Arch (simplifies initramfs tooling choices)?
IS_ARCH=false
if [[ -f /etc/arch-release ]]; then
  IS_ARCH=true
fi

PLY_CMD="plymouth-set-default-theme"
DESIRED_THEME="omarchy"

ensure_plymouth_present() {
  # Check if the administration helper exists
  if command -v "$PLY_CMD" >/dev/null 2>&1; then
    info "Found '$PLY_CMD' in PATH."
    return 0
  fi

  info "'$PLY_CMD' not found. Attempting to install 'plymouth' (best-effort)."

  # Prefer the repository helper if available for consistent behavior
  if command -v omarchy-pkg-add >/dev/null 2>&1; then
    info "Using 'omarchy-pkg-add' to install 'plymouth'..."
    if ! omarchy-pkg-add plymouth; then
      error "'omarchy-pkg-add' failed to install 'plymouth'."
      return 1
    fi
  elif [[ "$IS_ARCH" == true && command -v pacman >/dev/null 2>&1 ]]; then
    info "Installing 'plymouth' via pacman..."
    if ! sudo pacman -S --noconfirm --needed plymouth; then
      error "pacman failed to install 'plymouth'."
      return 1
    fi
  else
    warn "No automatic installer available for 'plymouth' (neither omarchy-pkg-add nor pacman found)."
    warn "Please install 'plymouth' manually if you want Plymouth support."
    return 1
  fi

  # Re-check presence
  if command -v "$PLY_CMD" >/dev/null 2>&1; then
    info "'$PLY_CMD' is now available."
    return 0
  fi

  warn "'$PLY_CMD' still not available after installing 'plymouth'. Some distros place helpers in non-standard locations."
  return 1
}

regenerate_initramfs() {
  # Regenerate initramfs so the new Plymouth theme (if set) ends up in the boot image.
  if command -v mkinitcpio >/dev/null 2>&1; then
    info "Regenerating initramfs with 'mkinitcpio -P'..."
    if sudo mkinitcpio -P; then
      info "mkinitcpio finished successfully."
      return 0
    else
      warn "mkinitcpio returned a non-zero status; initramfs may not include the Plymouth theme."
      return 1
    fi
  fi

  if command -v update-initramfs >/dev/null 2>&1; then
    info "Regenerating initramfs with 'update-initramfs -u'..."
    if sudo update-initramfs -u; then
      info "update-initramfs finished successfully."
      return 0
    else
      warn "update-initramfs returned a non-zero status; initramfs may not include the Plymouth theme."
      return 1
    fi
  fi

  info "No known initramfs tool found (mkinitcpio / update-initramfs). Skipping initramfs regeneration."
  return 0
}

current_theme_is_desired() {
  # Best-effort attempt to read the current theme. Different distros may behave differently;
  # many installations make the current theme available via the same helper with no args.
  local current=""
  if command -v "$PLY_CMD" >/dev/null 2>&1; then
    current="$($PLY_CMD 2>/dev/null || true)"
  fi

  # If the helper did not return something, try to inspect common theme locations quickly.
  if [[ -z "$current" ]]; then
    if [[ -f /etc/plymouth/plymouthd.conf ]]; then
      current="$(awk -F= '/^Theme/ { gsub(/^[[:space:]]+|[[:space:]]+$/, \"\", $2); print $2; exit }' /etc/plymouth/plymouthd.conf || true)"
    fi
  fi

  [[ "$current" == "$DESIRED_THEME" ]]
}

set_desired_theme() {
  if current_theme_is_desired; then
    info "Plymouth theme is already set to '$DESIRED_THEME'."
    return 0
  fi

  info "Setting Plymouth default theme to '$DESIRED_THEME' (requires root)..."

  if ! command -v "$PLY_CMD" >/dev/null 2>&1; then
    error "'$PLY_CMD' is not available; cannot set Plymouth theme."
    return 1
  fi

  # Attempt to set the theme. This can fail if the theme is missing or permissions are insufficient.
  if sudo "$PLY_CMD" "$DESIRED_THEME"; then
    info "Requested Plymouth theme change completed."
  else
    warn "Setting theme with '$PLY_CMD' returned a non-zero status."
    return 1
  fi

  # Regenerate initramfs so the theme is included in boot image
  regenerate_initramfs || warn "Initramfs regeneration failed or was incomplete."
  return 0
}

main() {
  info "Starting Plymouth setup."

  # Try to ensure the helper/package is present. Non-fatal if this fails; we still attempt to set theme if possible.
  ensure_plymouth_present || warn "Plymouth helper/package could not be fully ensured; continuing best-effort."

  # If plymouth administration helper now exists, attempt to set theme
  if command -v "$PLY_CMD" >/dev/null 2>&1; then
    if set_desired_theme; then
      info "Plymouth theme setup succeeded (or no change needed)."
    else
      warn "Plymouth theme setup encountered issues; please inspect the output and correct manually if required."
    fi
  else
    warn "Plymouth administration helper unavailable; skipping theme set."
  fi

  info "Plymouth setup complete."
  return 0
}

# Run
main "$@"
