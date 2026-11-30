# Windows Control v4.0 (WindowsAzz)

All-in-one PowerShell WPF utility (Minimalist Light Bento UI) untuk **Windows 10 & Windows 11**.

## Jalankan Langsung (1 Baris PowerShell)

Buka **PowerShell** (Administrator atau biasa — otomatis meminta UAC & mode `-STA`):

```powershell
irm "https://raw.githubusercontent.com/DHUB-X/WindowsAzz/main/WindowsControl.ps1" | iex
```

Atau jalankan secara lokal lewat `Run_WindowsControl.bat`.

## Fitur Utama (5 Tab)

1. **Updates (`Windows Update Control`)**
   - **Security Only** (preset CTT WinUtil: tunda feature update 365 hari, security 4 hari, blokir driver WU).
   - **Pause Update 20 Tahun** & **Manual Update Only** (`NoAutoUpdate=1`, `AUOptions=2` — tidak cek/download otomatis sampai Anda klik *Check for updates*).
   - **Hard Block 5-Layer** & **Unblock** dengan backup otomatis.
   - **Driver Updates** toggle, **Target Release** masked input (`22H2`, `24H2`, `25H2`), & **Factory Reset**.
2. **Cleaning (`Windows Deep Cleaner`)**
   - 7 tahap pembersihan otomatis di background (Temp, SoftwareDistribution & DO Cache, Crash Dumps/WER/Logs/UWP TempState, Recycle Bin & DNS, Disk Cleanup `cleanmgr`, dan DISM WinSxS).
3. **Repair (`System Repair Tools`)**
   - System Restore Point, System Health (`DISM /RestoreHealth` + `SFC /scannow`), Network Stack Reset, Microsoft Store Repair, Icon & Thumbnail Cache Rebuild, dan Windows Update Components Repair.
4. **Security (`Optimize Windows Security`)**
   - Menekan beban CPU & RAM Windows Defender (`MsMpEng.exe`) **tanpa mematikan Real-Time Protection**: CPU Limit 1% (min. mesin 5%) + Low Priority, Idle-Only Scheduled Tasks & Anti Boot Spike, Light Scan Scope (hemat RAM), Telemetry & Cache Trimmer, opsional Core Isolation (VBS & HVCI), dan Smart Folder Exclusions.
5. **Remove AI (`Remove Windows AI & Copilot` — 33 Item)**
   - Gabungan CTT WinUtil + Winhance: hapus/matikan Windows Copilot & Shell, Recall / Click to Do / AI Privacy, Microsoft Edge AI & Copilot, Microsoft Office Copilot & AI (Word, Excel, PowerPoint, OneNote, Outlook, Publisher, Access), Paint / Notepad / Search Highlights & Widgets AI, serta uninstall paket Appx AI (`*Copilot*`, `MicrosoftOfficeHub`, `CoreAI`, `Cortana`, `BingSearch`, `Clipchamp`).

## Logging Otomatis
Semua aktivitas otomatis tersimpan ke `logs\last_run.log` dan `logs\wincontrol_<timestamp>.log`.
