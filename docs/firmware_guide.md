# Firmware Tool

Script: `tools/ckb_firmware_tool.sh`. Run with no argument for the menu, or pass a number directly.

```bash
cd ~/projects/trezor-ckb-dev/tools
```

## Commands

| # | Name | Description |
|---|---|---|
| 1 | `build-unix` | build firmware for the emulator |
| 2 | `run-emulator` | run the emulator |
| 3 | `build-firmware` | build firmware for the device |
| 4 | `flash` | flash the connected device |
| 5 | `make-protobuf` | regenerate protobuf bindings |
| 6 | `unlock-help` | bootloader unlock instructions |

## 1. Build & run on the emulator

```bash
./ckb_firmware_tool.sh 1   # build-unix
./ckb_firmware_tool.sh 2   # run-emulator
```

After editing firmware code, re-run `1` then `2`.

## 2. Build & run on a physical device

One-time per device — unlock the bootloader:

![Safe 7 boot screen after bootloader unlock](pictures/safe_unlock.png)

*Safe 7 boot screen shown after the bootloader has been unlocked.*


```bash
./ckb_firmware_tool.sh 6   # prints unlock instructions; follow them manually
```

Then for every new build:

```bash
./ckb_firmware_tool.sh 3   # build-firmware
./ckb_firmware_tool.sh 4   # flash (asks for confirmation)
```
