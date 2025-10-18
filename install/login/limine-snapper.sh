#!/bin/bash
#
# limine-snapper.sh
#
# Ensure limine + snapper integration is installed and configured on x86_64 systems.
# This file merges local (x86 guard) and upstream (package install + configuration)
# behaviors. It is idempotent and safe to run multiple times.
#
# High level:
#  - Only run on x86_64 (limine/UKI tooling is x86-only in this installer)
#  - Ensure necessary packages are present (limine-snapper-sync, limine-mkinitcpio-hook)
#  - Write MKINITCPIO hooks file used by the limine mkinitcpio integration
#  - Write /etc/default/limine based on existing limine config cmdline
#  - Create /boot/limine.conf for branding / default values
#  - Create/tweak snapper configs (root/home), disable timeline and lower counts
#  - Enable the limine-snapper-sync service (using chrootable helper when present)
#  - Re-enable mkinitcpio pacman hooks if they were disabled
#  - Run limine-update and (if on EFI) adjust efibootmgr entries for Omarchy UKI
#
# This script will exit 0 when it is a no-op (non-x86_64), and will exit non-zero
# for unexpected failures during actual configuration steps.
set -euo pipefail

log()  { printf '%s\n' "[limine-snapper] $*"; }
info() { log "$*"; }
err()  { printf '%s\n' "[limine-snapper][ERROR] $*" >&2; }

# Only applicable on x86_64: limine & UKI workflows are not relevant on aarch64 / arm.
ARCH="$(uname -m || echo unknown)"
if [[ "$ARCH" != "x86_64" ]]; then
  info "Machine architecture is '$ARCH' - skipping limine/snapper configuration."
  exit 0
fi

# pacman availability check (script is for Arch-based systems)
if ! command -v pacman >/dev/null 2>&1; then
  err "pacman not found; this script targets Arch-based systems. Skipping."
  exit 0
fi

# Install helper packages that integrate limine with snapper/mkinitcpio.
# This follows upstream advice: ensure limine-snapper-sync and limine-mkinitcpio-hook are present.
info "Installing limine integration packages (limine-snapper-sync, limine-mkinitcpio-hook) if needed..."
sudo pacman -S --noconfirm --needed limine-snapper-sync limine-mkinitcpio-hook || {
  err "Failed to install limine integration packages via pacman."
  exit 1
}

# Ensure mkinitcpio has our desired hook sequence for UKI/snapper integration.
info "Writing /etc/mkinitcpio.conf.d/omarchy_hooks.conf..."
sudo tee /etc/mkinitcpio.conf.d/omarchy_hooks.conf >/dev/null <<'EOF'
HOOKS=(base udev plymouth keyboard autodetect microcode modconf kms keymap consolefont block encrypt filesystems fsck btrfs-overlayfs)
EOF

# Detect whether we are using an EFI layout (limine under /boot/EFI) or classic /boot.
EFI=
if [[ -f /boot/EFI/BOOT/limine.conf ]] || [[ -f /boot/EFI/limine/limine.conf ]]; then
  EFI=true
fi

# Pick limine config path depending on EFI/BIOS
if [[ -n "${EFI:-}" ]]; then
  if [[ -f /boot/EFI/BOOT/limine.conf ]]; then
    limine_config="/boot/EFI/BOOT/limine.conf"
  else
    limine_config="/boot/EFI/limine/limine.conf"
  fi
else
  limine_config="/boot/limine/limine.conf"
fi

if [[ ! -f "$limine_config" ]]; then
  err "Limine config not found at expected location: $limine_config"
  err "If you intend to use limine, ensure limine and its config are installed, then re-run."
  exit 1
fi

# Extract the cmdline entry from limine config (if present)
CMDLINE="$(grep -E '^[[:space:]]*cmdline:' "$limine_config" | head -1 | sed -E 's/^[[:space:]]*cmdline:[[:space:]]*//')"

# Write /etc/default/limine with conservative defaults and UKI config
info "Writing /etc/default/limine..."
sudo tee /etc/default/limine >/dev/null <<EOF
TARGET_OS_NAME="Omarchy"

ESP_PATH="/boot"

KERNEL_CMDLINE[default]="$CMDLINE"
KERNEL_CMDLINE[default]+=" quiet splash"

ENABLE_UKI=yes
CUSTOM_UKI_NAME="omarchy"

ENABLE_LIMINE_FALLBACK=yes

# Discover other bootloaders on the system to populate fallback entries
FIND_BOOTLOADERS=yes

# Prefer snapshots in the boot order and limit snapshot count
BOOT_ORDER="*, *fallback, Snapshots"
MAX_SNAPSHOT_ENTRIES=5

# Snapshot format preferences:
# 5 => btrfs-shared-snapper-shim (example/choice may vary per upstream)
SNAPSHOT_FORMAT_CHOICE=5
EOF

# If we're not on EFI, disable UKI/fallback options that only make sense on EFI
if [[ -z "${EFI:-}" ]]; then
  info "Non-EFI system detected; removing ENABLE_UKI/ENABLE_LIMINE_FALLBACK from /etc/default/limine"
  sudo sed -i '/^ENABLE_UKI=/d; /^ENABLE_LIMINE_FALLBACK=/d' /etc/default/limine || true
fi

# Provide a default /boot/limine.conf. Upstream repositories typically supply a richer default;
# keep a conservative, safe default sufficient for OMARCHY.
info "Writing /boot/limine.conf (branding + defaults)..."
sudo tee /boot/limine.conf >/dev/null <<'EOF'
### Minimal limine.conf for Omarchy
default_entry: 1
interface_branding: Omarchy Bootloader
interface_branding_color: 2
default_entry: 1
hash_mismatch_panic: no

# Theme / colors (neutral defaults)
term_background: 1a1b26
backdrop: 1a1b26

# Text palette (fallback)
term_palette: 15161e;f7768e;9ece6a;e0af68;7aa2f7;bb9af7;7dcfff;a9b1d6
term_palette_bright: 414868;f7768e;9ece6a;e0af68;7aa2f7;bb9af7;7dcfff;c0caf5
term_foreground: c0caf5
term_foreground_bright: c0caf5
term_background_bright: 24283b
EOF

# If we are running a full system install (not an ISO/chroot installer), ensure snapper configs exist.
if [[ -z "${OMARCHY_CHROOT_INSTALL:-}" ]]; then
  info "Ensuring snapper configs for 'root' and 'home' exist..."
  if ! sudo snapper list-configs 2>/dev/null | grep -q '^root$'; then
    info "Creating snapper config: root"
    sudo snapper -c root create-config / || err "Failed to create root snapper config (continuing)"
  fi

  if ! sudo snapper list-configs 2>/dev/null | grep -q '^home$'; then
    info "Creating snapper config: home"
    # Create home config only if /home exists
    if [[ -d /home ]]; then
      sudo snapper -c home create-config /home || err "Failed to create home snapper config (continuing)"
    fi
  fi
fi

# Tweak snapper defaults for smaller retention (less disk pressure for new users)
info "Tuning snapper defaults: disabling timeline and lowering snapshot counts..."
sudo sed -i 's/^TIMELINE_CREATE="yes"/TIMELINE_CREATE="no"/' /etc/snapper/configs/{root,home} 2>/dev/null || true
sudo sed -i 's/^NUMBER_LIMIT="50"/NUMBER_LIMIT="5"/' /etc/snapper/configs/{root,home} 2>/dev/null || true
sudo sed -i 's/^NUMBER_LIMIT_IMPORTANT="10"/NUMBER_LIMIT_IMPORTANT="5"/' /etc/snapper/configs/{root,home} 2>/dev/null || true

# Enable limine snapper service. Prefer installer helper if available (works for chroot).
if command -v chrootable_systemctl_enable >/dev/null 2>&1; then
  info "Enabling limine-snapper-sync.service (using chrootable_systemctl_enable)"
  chrootable_systemctl_enable limine-snapper-sync.service || true
else
  info "Enabling limine-snapper-sync.service (systemctl fallback)"
  sudo systemctl enable --now limine-snapper-sync.service || true
fi

# Re-enable the mkinitcpio pacman hooks if they were temporarily disabled by packaging scripts.
# Some installers disable hook files by renaming them with a .disabled suffix; restore them.
if [[ -f /usr/share/libalpm/hooks/90-mkinitcpio-install.hook.disabled ]]; then
  info "Re-enabling mkinitcpio install hook"
  sudo mv /usr/share/libalpm/hooks/90-mkinitcpio-install.hook.disabled /usr/share/libalpm/hooks/90-mkinitcpio-install.hook || true
fi

if [[ -f /usr/share/libalpm/hooks/60-mkinitcpio-remove.hook.disabled ]]; then
  info "Re-enabling mkinitcpio remove hook"
  sudo mv /usr/share/libalpm/hooks/60-mkinitcpio-remove.hook.disabled /usr/share/libalpm/hooks/60-mkinitcpio-remove.hook || true
fi

# Update limine (regenerate entries or UKI metadata)
info "Running limine-update..."
sudo limine-update || err "limine-update returned non-zero (continuing)"

# If EFI present, perform some efibootmgr housekeeping:
# - remove potentially installer-created 'Arch Linux Limine' stale entries
# - try to create a friendly 'Omarchy' entry pointing to found UKI, skipping some vendors
if [[ -n "${EFI:-}" && -x "$(command -v efibootmgr 2>/dev/null || true)" ]]; then
  info "Removing stale 'Arch Linux Limine' efibootmgr entries (if any)..."
  if efibootmgr >/dev/null 2>&1; then
    while IFS= read -r bootnum; do
      sudo efibootmgr -b "$bootnum" -B >/dev/null 2>&1 || true
    done < <(efibootmgr | grep -E "^Boot[0-9]{4}\\*? Arch Linux Limine" | sed 's/^Boot\([0-9]\{4\}\).*/\1/' || true)
  fi

  # Avoid adding UKI entries on certain BIOS vendors that don't support it well (conservative)
  BIOS_VENDOR="$(cat /sys/class/dmi/id/bios_vendor 2>/dev/null || true)"
  if [[ -n "$BIOS_VENDOR" ]]; then
    if echo "$BIOS_VENDOR" | grep -qi "American Megatrends" || echo "$BIOS_VENDOR" | grep -qi "Apple"; then
      info "Detected BIOS vendor: '$BIOS_VENDOR' \u2014 skipping automatic efibootmgr UKI creation."
    else
      info "Attempting to add an 'Omarchy' efibootmgr entry for UKI if a UKI/EFI exists..."
      # Find a candidate UKI/EFI file
      uki_path="$(find /boot/EFI/Linux/ -type f -name 'omarchy*.efi' -print -quit 2>/dev/null || true)"
      if [[ -n "$uki_path" ]]; then
        uki_file="$(basename "$uki_path")"
        # Resolve disk and partition for /boot mountpoint
        boot_src="$(findmnt -n -o SOURCE /boot 2>/dev/null || true)"
        if [[ -n "$boot_src" ]]; then
          disk="$(echo "$boot_src" | sed 's/p\?[0-9]*$//')"
          part="$(echo "$boot_src" | grep -o 'p\?[0-9]*$' | sed 's/^p//')"
          if [[ -n "$disk" && -n "$part" ]]; then
            info "Creating efibootmgr entry: loader=\\\\EFI\\\\Linux\\\\$uki_file on disk $disk part $part"
            sudo efibootmgr --create --disk "$disk" --part "$part" --label "Omarchy" --loader "\\EFI\\Linux\\$uki_file" >/dev/null 2>&1 || true
          else
            info "Unable to determine disk/partition for /boot (found $boot_src); skipping efibootmgr creation."
          fi
        else
          info "Could not determine /boot device; skipping efibootmgr creation."
        fi
      else
        info "No Omarchy UKI/EFI file found under /boot/EFI/Linux/; skipping efibootmgr creation."
      fi
    fi
  fi
else
  info "EFI not detected or efibootmgr not available; skipping efibootmgr work."
fi

info "limine + snapper configuration finished (x86_64 path)."
exit 0
