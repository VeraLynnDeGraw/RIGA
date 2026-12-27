# 🧟‍♀️ RIGAMORTIS REVIVAL

**An owner's manual for the machine that didn't come with one.**

A terminal health board and guide for Linux laptops, written for people who aren't sure what they're looking at. It checks vital signs, admits what it doesn't know, and never calls a missing pulse "OK."

> ⚠️ **Melting, swelling, smoke or a sweet chemical smell? Close this page and step away from the machine.** If it smokes or hisses, get out and call emergency services. No script can fix that, and an OK status does not prove hardware is safe.

## 🩺 The vital signs

| Status | Plain English |
| :--- | :--- |
| `OK` | Inside the limits this tool uses |
| `UNKNOWN` | Data is missing. Not the same as fine |
| `CHECK` | Running hot, or a fan reads 0 RPM |
| `FAULT` | Critical heat, or a battery reading 0 V |

## 🔑 Turn the key

Needs Linux and zsh. From this folder:

```zsh
zsh riga.zsh          # menu board
zsh riga.zsh manual   # the owner's manual
```

## 🔎 RIGA commands

One-time setup, from this folder (needs `~/.local/bin` on your PATH):

```zsh
mkdir -p ~/.local/bin
chmod +x riga.zsh
ln -s "$PWD/riga.zsh" ~/.local/bin/riga
```

| Command | Inspects |
| :--- | :--- |
| `riga audit` | Everything, saved to a file |
| `riga temp` / `battery` / `fans` / `gpu` | One labeled target |
| `riga stats` / `storage` / `alerts` | History, drives and alerts |
| `riga manual` | Owner's manual |

## 🧰 In the glovebox

- **Health check:** temperatures, battery, fans and NVIDIA GPU
- **Cooling guard:** warns when hot, lists busy programs, and can select power-saver if you say yes
- **Stats:** lowest, average and highest temperature from guard runs
- **Cards and drives:** space and recent errors, without formatting or repairing
- **Ready to code:** tool checklist and an optional project with its own `.venv`
- **Reports:** save readings to show a technician
- **Owner's manual:** 12 chapters, including a full command index

Uses `nvidia-smi`, `powerprofilesctl`, `lsblk` and `journalctl` for some features. `python3` is needed for tests and new projects.

## 🚫 What this mechanic can't do

- Control fans or guarantee cooling
- See swelling or heat damage
- Repair a battery, card or drive
- Tell you why something failed

It reads hardware and doesn't repair it. It does write its own reports, alerts and temperature log to `~/.local/state/rig-thermal-agent/`, and only changes your power profile or creates a project when you agree.

## 🧪 Crash tests

```zsh
python3 -m unittest -v test_riga
```

The 14 tests use fake sensors, so no laptop gets cooked. They don't prove the readings are correct on your hardware.

## 📜 License

MIT. See the repository's `LICENSE`.
