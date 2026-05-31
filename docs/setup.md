# Setup

## 1) Clone

```bash
mkdir -p ~/projects && cd ~/projects
git clone -b dev          https://github.com/quantumpurse/trezor-ckb-dev.git
git clone -b ckb-ecdsa-dev https://github.com/quantumpurse/trezor-firmware.git
git clone -b ckb-ecdsa-dev https://github.com/quantumpurse/trezor-suite.git   # optional
```

## 2) Configure

Edit `~/projects/trezor-ckb-dev/tools/ckb_firmware_tool.sh`:

```bash
FIRMWARE_LOCAL="/home/<your-user>/projects/trezor-firmware"
TREZOR_MODEL="T3W1"
```

Edit `~/projects/trezor-ckb-dev/tools/ckb_suite_tool.sh`:

```bash
FIRMWARE_LOCAL="/home/<your-user>/projects/trezor-firmware"
SUITE_ROOT="/home/<your-user>/projects/trezor-suite"
```

Then:

```bash
chmod +x ~/projects/trezor-ckb-dev/tools/*.sh
```

## 3) First run

```bash
cd ~/projects/trezor-ckb-dev/tools
./ckb_firmware_tool.sh 1   # build-unix
./ckb_firmware_tool.sh 2   # run-emulator
```

## Quick fixes

- `FIRMWARE_LOCAL not found` → fix path in step 2.
- `.venv not found` → run `1` first.
- Emulator not showing over SSH → reconnect with `ssh -X`.
