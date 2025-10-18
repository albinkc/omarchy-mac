#!/bin/bash
#
# Login-phase orchestration script for Omarchy installer.
# This file is the merged union of both local (mac) and upstream login steps.
# Each step is invoked through `run_logged`, which the installer harness provides.
#
# The scripts invoked here are designed to be idempotent and safe to run
# multiple times; they perform tasks such as setting up Plymouth, keyrings,
# display/login managers, and bootloader/snapshot tooling.

# Ensure OMARCHY_INSTALL is set to a sensible default if not already provided.
OMARCHY_INSTALL=${OMARCHY_INSTALL:-"$HOME/.local/share/omarchy/install"}

# Plymouth/theme login visuals
run_logged "$OMARCHY_INSTALL/login/plymouth.sh"

# Default keyring and display manager setup (upstream additions)
run_logged "$OMARCHY_INSTALL/login/default-keyring.sh"
run_logged "$OMARCHY_INSTALL/login/sddm.sh"

# Limine + snapper integration and mkinitcpio hooks
run_logged "$OMARCHY_INSTALL/login/limine-snapper.sh"
run_logged "$OMARCHY_INSTALL/login/enable-mkinitcpio.sh"

# Alternative/legacy bootloader helpers (keep as union)
run_logged "$OMARCHY_INSTALL/login/alt-bootloaders.sh"
