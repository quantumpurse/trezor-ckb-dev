# Suite Tool

Script: `tools/ckb_suite_tool.sh`. Run with no argument for the menu, or pass a number directly.

```bash
cd ~/projects/trezor-ckb-dev/tools
```

## Commands

| # | Name | Description |
|---|---|---|
| 1 | `sync-proto` | copy `.proto` from firmware → suite |
| 2 | `build-proto` | run vendor pipeline to generate bindings (keep CKB files, revert the rest) |
| 3 | `run-desktop` | `yarn` + `yarn suite:dev:desktop` |

After any `.proto` change in firmware, run `1` then `2`. Then launch Suite with `3`.

## 1. Connect to the emulator

1. Start the emulator (see [firmware_guide.md](firmware_guide.md)).
2. Launch Suite:
   ```bash
   ./ckb_suite_tool.sh 3
   ```
3. Open the debug menu — tap the **Settings** icon 5 times in a row.

   ![Open Suite debug menu by tapping Settings 5 times](pictures/suite_debug_menu.png)

   ![New menu item will be showed](pictures/suite_debug_menu_show.png)

   *Tap the Settings icon 5 times to reveal the debug menu.*

4. In the debug menu, enable **Trezor connect over UDP** (emulator transport).

   ![Suite emulator setting — step 1](pictures/suite_emulator_setting_1.png)

   ![Suite emulator setting — step 2](pictures/suite_emulator_setting_2.png)

   ![Suite emulator setting — step 3](pictures/suite_emulator_setting_3.png)

   *Enable UDP transport so Suite talks to the emulator instead of a USB device.*

## 2. Connect to a physical device

1. Install the udev rules (Trezor device permissions on Linux).
   See: https://trezor.io/guides/trezorctl/udev-rules

   DEB-based distros (Ubuntu/Debian):
   ```bash
   wget https://data.trezor.io/udev/trezor-udev_2_all.deb
   sudo dpkg -i trezor-udev_2_all.deb
   ```

2. Plug in the Trezor device.
3. Launch Suite:
   ```bash
   ./ckb_suite_tool.sh 3
   ```
4. Open the debug menu — tap the **Settings** icon 5 times in a row.

   ![Open Suite debug menu by tapping Settings 5 times](pictures/suite_debug_menu.png)

   ![New menu item will be showed](pictures/suite_debug_menu_show.png)

   *Tap the Settings icon 5 times to reveal the debug menu.*

5. In the debug menu, **disable Trezor connect over UDP** so Suite uses USB and detects the physical device.

   ![Suite Safe 7 setting — step 1](pictures/suite_safe7_setting_1.png)

   ![Suite Safe 7 setting — step 2](pictures/suite_safe7_setting_2.png)

   *Disable UDP transport so Suite connects to the physical device over USB.*

   ![Suite Safe 7 setting — step 3](pictures/suite_safe7_setting_3.png)