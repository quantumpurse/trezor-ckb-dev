#!/usr/bin/env bash
#
# ckb_firmware_tool.sh — personal dev helper for trezor-firmware CKB work.
#
# Builds the emulator/physical-device firmware, runs the emulator, flashes
# a Trezor Safe 7 (T3W1), and regenerates protobuf bindings.
#
# Lives outside the firmware repo so it can be versioned independently.

set -euo pipefail

# ============================================================
# Configuration — edit these per machine
# ============================================================

FIRMWARE_LOCAL="/home/mlinux/quantumpurse/trezor-firmware"
TREZOR_MODEL="T3W1"
PROTOC_VERSION="3.19.6"
PROTOC_DIR="$HOME/protoc/$PROTOC_VERSION"

# ============================================================

SCRIPT_NAME="$(basename "$0")"

c_red=$'\033[31m'; c_green=$'\033[32m'; c_yellow=$'\033[33m'; c_dim=$'\033[2m'; c_off=$'\033[0m'

log()  { printf '%b\n' "$*"; }
ok()   { printf '%s✓%s %s\n' "$c_green" "$c_off" "$*"; }
warn() { printf '%s!%s %s\n' "$c_yellow" "$c_off" "$*"; }
err()  { printf '%s✗%s %s\n' "$c_red" "$c_off" "$*" >&2; }
step() { printf '\n%s==>%s %s\n' "$c_green" "$c_off" "$*"; }

require_paths() {
    [[ -d "$FIRMWARE_LOCAL" ]] \
        || { err "FIRMWARE_LOCAL not found: $FIRMWARE_LOCAL"; exit 1; }
}

# Run a command inside nix-shell with devTools=true, from the firmware repo
# root. Sets NIX_PATH and sources ~/.bashrc first (matches the manual flow).
nix_run() {
    export NIX_PATH="nixpkgs=$HOME/.nix-defexpr/channels/nixpkgs:$HOME/.nix-defexpr/channels"
    # shellcheck disable=SC1090
    source "$HOME/.bashrc" 2>/dev/null || true
    cd "$FIRMWARE_LOCAL"
    nix-shell --arg devTools true --run "$1"
}

# ============================================================
# Commands
# ============================================================

cmd_build_unix() {
    require_paths
    step "Build firmware (unix emulator) TREZOR_MODEL=$TREZOR_MODEL"
    nix_run "uv sync && source .venv/bin/activate && cd core && make build_unix TREZOR_MODEL=$TREZOR_MODEL"
    ok "build_unix done"
}

cmd_run_emulator() {
    require_paths
    step "Starting emulator"
    cd "$FIRMWARE_LOCAL"
    [[ -f .venv/bin/activate ]] \
        || { err ".venv not found — run build-unix first"; exit 1; }
    # shellcheck disable=SC1091
    source .venv/bin/activate
    cd core
    exec python emu.py
}

cmd_build_firmware() {
    require_paths
    step "Build firmware (physical Safe 7) TREZOR_MODEL=$TREZOR_MODEL"
    nix_run "uv sync && source .venv/bin/activate && cd core && uv run make build_firmware TREZOR_MODEL=$TREZOR_MODEL"
    ok "build_firmware done → $FIRMWARE_LOCAL/core/build/firmware/firmware.bin"
}

cmd_flash() {
    require_paths
    local fw="$FIRMWARE_LOCAL/core/build/firmware/firmware.bin"
    if [[ ! -f "$fw" ]]; then
        err "firmware.bin not found at $fw — run build-firmware first"
        exit 1
    fi
    warn "About to flash firmware to PHYSICAL device. Continue? [y/N]"
    read -r confirm
    if [[ "$confirm" != "y" && "$confirm" != "Y" ]]; then
        log "cancelled."
        return 0
    fi
    step "Flashing firmware"
    cd "$FIRMWARE_LOCAL"
    [[ -f .venv/bin/activate ]] \
        || { err ".venv not found — run build-unix or build-firmware first"; exit 1; }
    # shellcheck disable=SC1091
    source .venv/bin/activate
    cd core
    trezorctl firmware-update -f build/firmware/firmware.bin
    ok "flash done"
}

# Instructions-only: print step-by-step guide + warnings for unlocking the
# bootloader on a physical Safe 7. We do NOT execute anything here — too
# destructive for a menu option.
cmd_unlock_bootloader_help() {
    log ""
    log "${c_red}╔════════════════════════════════════════════════════════════════╗${c_off}"
    log "${c_red}║   UNLOCK BOOTLOADER — PHYSICAL DEVICE — READ ALL WARNINGS     ║${c_off}"
    log "${c_red}╚════════════════════════════════════════════════════════════════╝${c_off}"
    log ""
    log "${c_red}⚠  IRREVERSIBLE${c_off}  — once unlocked, the bootloader CANNOT be re-locked."
    log "${c_red}⚠  WIPES DEVICE${c_off}  — the unlock procedure factory-resets the Trezor;"
    log "                   ALL keys/seeds/PINs/passphrases on it are erased."
    log "${c_red}⚠  PERMANENT MARK${c_off} — the device will forever display 'BOOTLOADER UNLOCKED'"
    log "                   on every boot and show a red unlocked-padlock icon."
    log "${c_red}⚠  WARRANTY VOID${c_off} — SatoshiLabs treats unlocked devices as out of warranty."
    log "${c_red}⚠  SECURITY RISK${c_off} — unlocked bootloader will accept ANY firmware (unsigned,"
    log "                   custom, malicious). Do NOT store real funds on this device."
    log "${c_red}⚠  NO RESALE${c_off}    — never sell/give away an unlocked Trezor; the next owner"
    log "                   cannot trust the device."
    log ""
    log "${c_yellow}Use this ONLY on a dev device that:${c_off}"
    log "  - has no real funds,"
    log "  - is dedicated for testing custom firmware (e.g. your CKB build),"
    log "  - has its seed safely backed up if you care about it (it'll be wiped)."
    log ""
    log "${c_dim}─────────────────────────────────────────────────────────────────${c_off}"
    log "${c_green}Steps (run these manually — copy / paste one by one):${c_off}"
    log ""
    log "  ${c_dim}# 1. Go to the firmware repo${c_off}"
    log "  cd $FIRMWARE_LOCAL"
    log ""
    log "  ${c_dim}# 2. Activate the python venv (provides trezorctl)${c_off}"
    log "  source .venv/bin/activate"
    log ""
    log "  ${c_dim}# 3. Issue the unlock command${c_off}"
    log "  trezorctl device unlock-bootloader"
    log ""
    log "${c_dim}─────────────────────────────────────────────────────────────────${c_off}"
    log "${c_green}On the device:${c_off} confirm the prompt (hold/press as instructed)."
    log "${c_green}After unlock:${c_off} device reboots into bootloader; flash custom firmware"
    log "             with option 4 (flash) of this script."
    log ""
}

cmd_make_protobuf() {
    require_paths

    # Step 1: install protoc $PROTOC_VERSION if missing
    if [[ ! -x "$PROTOC_DIR/bin/protoc" ]]; then
        step "Downloading protoc $PROTOC_VERSION"
        mkdir -p "$PROTOC_DIR"
        local zip="/tmp/protoc-$PROTOC_VERSION-linux-x86_64.zip"
        wget -O "$zip" \
            "https://github.com/protocolbuffers/protobuf/releases/download/v$PROTOC_VERSION/protoc-$PROTOC_VERSION-linux-x86_64.zip"
        unzip -o "$zip" -d "$PROTOC_DIR"
        ok "installed: $("$PROTOC_DIR/bin/protoc" --version)"
    else
        ok "protoc already present: $("$PROTOC_DIR/bin/protoc" --version)"
    fi

    # Step 2: make protobuf in venv with protoc on PATH
    step "make protobuf"
    cd "$FIRMWARE_LOCAL"
    [[ -f .venv/bin/activate ]] \
        || { err ".venv not found — run build-unix first"; exit 1; }
    # shellcheck disable=SC1091
    source .venv/bin/activate
    PATH="$PROTOC_DIR/bin:$PATH" make protobuf
    ok "make protobuf done"
}

# ============================================================
# Menu
# ============================================================

show_menu() {
    log ""
    log "${c_green}╔════════════════════════════════════════════╗${c_off}"
    log "${c_green}║   CKB Firmware Dev Tool                    ║${c_off}"
    log "${c_green}╚════════════════════════════════════════════╝${c_off}"
    log "  ${c_green}1${c_off})  build-unix       ${c_dim}— build emulator firmware ($TREZOR_MODEL)${c_off}"
    log "  ${c_green}2${c_off})  run-emulator     ${c_dim}— start python emu.py${c_off}"
    log "  ${c_green}3${c_off})  build-firmware   ${c_dim}— build for physical Safe 7 ($TREZOR_MODEL)${c_off}"
    log "  ${c_green}4${c_off})  flash            ${c_dim}— trezorctl firmware-update (confirms)${c_off}"
    log "  ${c_green}5${c_off})  make-protobuf    ${c_dim}— install protoc + make protobuf${c_off}"
    log "  ${c_green}6${c_off})  unlock-help      ${c_dim}— how to unlock bootloader (instructions only)${c_off}"
    log "  ${c_green}0${c_off})  exit"
    log ""
}

run_choice() {
    local choice="$1"
    case "$choice" in
        1) cmd_build_unix ;;
        2) cmd_run_emulator ;;
        3) cmd_build_firmware ;;
        4) cmd_flash ;;
        5) cmd_make_protobuf ;;
        6) cmd_unlock_bootloader_help ;;
        0|q|quit|exit) return 1 ;;
        '') ;;
        *) err "invalid choice: $choice" ;;
    esac
    return 0
}

# ============================================================
# Dispatch
# ============================================================

main() {
    # Non-interactive: ./ckb_firmware_tool.sh 1   →  run option 1 once
    if [[ $# -gt 0 ]]; then
        run_choice "$1" || exit 0
        exit 0
    fi

    # Interactive menu loop
    while true; do
        show_menu
        read -r -p "Select option: " choice
        if ! run_choice "$choice"; then
            log "bye."
            break
        fi
    done
}

main "$@"
