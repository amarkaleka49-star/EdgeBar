<div align="center">

# ⚡ EdgeBar

### Ultra-Lightweight Slide-In Right-Edge App Sidebar for Windows 10 / 11

**Single 32 KB File · 100% Offline · Zero Dependencies · No Focus Stealing**

[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0078D6?style=for-the-badge&logo=windows)](https://github.com/amarkaleka49-star/EdgeBar)
[![Size](https://img.shields.io/badge/Size-32%20KB%20Single%20File-8B5CF6?style=for-the-badge)](https://github.com/amarkaleka49-star/EdgeBar)
[![License: MIT](https://img.shields.io/badge/License-MIT-22C55E?style=for-the-badge)](LICENSE)
[![Release](https://img.shields.io/github/v/release/amarkaleka49-star/EdgeBar?style=for-the-badge&color=F59E0B)](https://github.com/amarkaleka49-star/EdgeBar/releases)

*Pin your favorite apps to a sleek translucent slide-out sidebar on the right edge of your screen — inspired by Samsung Edge Panels, built natively for Windows.*

</div>

---

## ✨ Features

- **⚡ Instant Slide-In Sidebar** — Move your cursor to the middle of the **right edge** of your screen and EdgeBar glides out in `75 ms` (hides cleanly in `50 ms`).
- **🎯 Never Steals Window Focus** — Uses native Win32 `WS_EX_NOACTIVATE` & `WS_EX_TOOLWINDOW` flags so hovering or clicking never interrupts your workflow.
- **🖼️ High-DPI Native App Icons** — Embedded C# `IShellItemImageFactory` extracts crisp, transparent PNG icons directly from Windows Shell.
- **📌 Pin Up to 7 Favorite Apps** — Persistent pins stored locally in `%APPDATA%\EdgeBar\pinned.txt` with smooth hover glow and clean glass styling.
- **🪶 Single-File, Zero Bloat** — Everything (installer, hidden VBS launcher, Win32 C# icon extractor, and WPF UI) lives inside one `32 KB` file (`EdgeBar.bat`). Works **100% offline** with **no admin rights** and **auto-starts with Windows**.

---

## 🚀 Quick Start (5 Seconds)

1. Download **`EdgeBar.bat`** from [**Releases**](https://github.com/amarkaleka49-star/EdgeBar/releases) (or directly from this repo).
2. Double-click **`EdgeBar.bat`** — it installs silently into `%APPDATA%\EdgeBar`, adds itself to Windows startup, and launches immediately.
3. Move your mouse to the **middle of the right edge** of your screen to reveal EdgeBar!

---

## 🎨 Easy Customization

Open the top of `EdgeBar.bat` (or `%APPDATA%\EdgeBar\bar.ps1`) to tweak look & feel in seconds:

```powershell
$VisibleSlots  = 3            # Icons visible at once
$MaxPinned     = 7            # Maximum pinned apps
$TopColor      = '#C61F2430'  # Top translucent glass color (AARRGGBB)
$BottomColor   = '#C2141820'  # Bottom translucent glass color
$HoverColor    = '#26FFFFFF'  # Soft hover highlight glow
$SlotHeight    = 60           # Icon slot height (px)
$BarWidth      = 56           # Sidebar width (px)
$ShowMs        = 75           # Slide-in animation speed (ms)
$HideMs        = 50           # Slide-out animation speed (ms)
$HotHalfHeight = 110          # Vertical trigger zone around screen center (px)
```

---

## 🧹 Uninstall

To remove EdgeBar completely:
1. Exit EdgeBar from the system tray icon (or stop its PowerShell process).
2. Delete `%APPDATA%\EdgeBar` and remove the `EdgeBar` entry from `HKCU:\Software\Microsoft\Windows\CurrentVersion\Run`.

---

## 📄 License

Released under the [MIT License](LICENSE).

<div align="center">

**Like EdgeBar? Give it a ⭐ star on GitHub!**

</div>
