# ============================================================================
# WINDOWS CONTROL v4.0 (Pure ASCII - Aman untuk PowerShell 5.1)
# Tabs: Updates | Cleaning | Repair | Security | Remove AI
# Logging: Otomatis tersimpan ke logs\last_run.log & logs\wincontrol_<timestamp>.log
# ============================================================================
. {
$ErrorActionPreference = 'Stop'

# 1. AUTO-ELEVATE KE ADMINISTRATOR & MODE -STA (MENDUKUNG FILE LOKAL DAN irm | iex)
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
$isAdmin   = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$isSta     = ([System.Threading.Thread]::CurrentThread.ApartmentState -eq 'STA')
if ((-not $isAdmin) -or (-not $isSta)) {
    $targetFile = $PSCommandPath
    $fromIex    = [string]::IsNullOrEmpty($targetFile)
    if ($fromIex) {
        $scriptBody = $null
        try {
            if ($MyInvocation.MyCommand -and $MyInvocation.MyCommand.ScriptBlock) {
                $scriptBody = $MyInvocation.MyCommand.ScriptBlock.ToString()
            } elseif ($MyInvocation.MyCommand -and $MyInvocation.MyCommand.Definition) {
                $scriptBody = $MyInvocation.MyCommand.Definition
            }
        } catch {}
        if ([string]::IsNullOrWhiteSpace($scriptBody)) {
            Write-Host "ERROR: Gagal menangkap isi skrip untuk elevasi. Jalankan PowerShell sebagai Administrator." -ForegroundColor Red
            return
        }
        $bootDir = Join-Path $env:LOCALAPPDATA "WindowsControl"
        if (-not (Test-Path -LiteralPath $bootDir)) { New-Item -Path $bootDir -ItemType Directory -Force | Out-Null }
        $targetFile = Join-Path $bootDir "WindowsControl_Run.ps1"
        $utf8NoBom  = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($targetFile, $scriptBody, $utf8NoBom)
    }
    $launchArgs = "-STA -NoProfile -ExecutionPolicy Bypass -File `"$targetFile`""
    if (-not $isAdmin) {
        Start-Process -FilePath "powershell.exe" -ArgumentList $launchArgs -Verb RunAs
    } else {
        Start-Process -FilePath "powershell.exe" -ArgumentList $launchArgs
    }
    if ($fromIex) { return } else { exit 0 }
}

try {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms
} catch {
    Write-Host "ERROR memuat WPF: $($_.Exception.Message)" -ForegroundColor Red
    if ($PSCommandPath) { Read-Host "Tekan Enter untuk keluar"; exit 1 } else { return }
}

# Sembunyikan jendela console hitam (hanya saat jalan dari file/.bat, bukan iex interaktif)
if (-not ('WCTL.NativeWin' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace WCTL {
    public static class NativeWin {
        [DllImport("kernel32.dll")]
        public static extern IntPtr GetConsoleWindow();

        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
        public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);

        [DllImport("shell32.dll")]
        public static extern void SHChangeNotify(int wEventId, uint uFlags, IntPtr dwItem1, IntPtr dwItem2);
    }
}
'@
}
if (-not [string]::IsNullOrEmpty($PSCommandPath)) {
    try {
        $hwnd = [WCTL.NativeWin]::GetConsoleWindow()
        if ($hwnd -ne [IntPtr]::Zero) { [void][WCTL.NativeWin]::ShowWindow($hwnd, 0) }
    } catch {}
}

$ErrorActionPreference = 'Continue'

# ============================================================================
# KONFIGURASI GLOBAL & DETEKSI OS
# ============================================================================
$script:BackupDir   = Join-Path $env:ProgramData "WUControlCenter"
$script:BackupFile  = Join-Path $script:BackupDir "hardblock_backup.json"
$script:AppDir      = if ($PSScriptRoot) { $PSScriptRoot } else { Join-Path $env:LOCALAPPDATA "WindowsControl" }
$script:LogDir      = Join-Path $script:AppDir "logs"
$script:LastLogPath = Join-Path $script:LogDir "last_run.log"
$script:SessLogPath = Join-Path $script:LogDir ("wincontrol_{0}.log" -f (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
$script:LastWriter  = $null
$script:SessWriter  = $null
$script:LogLock     = New-Object object

$script:HardSvcs        = @('wuauserv', 'UsoSvc', 'WaaSMedicSvc', 'DoSvc', 'uhssvc')
$script:HardLockSvcs    = @('WaaSMedicSvc', 'uhssvc')
$script:IfeoTargets     = @(
    'UsoClient.exe',
    'MusNotification.exe',
    'MusNotificationUx.exe',
    'MoUsoCoreWorker.exe',
    'WaaSMedicAgent.exe',
    'SIHClient.exe'
)
$script:HardIfeoTargets = @(
    'MusNotification.exe',
    'MusNotificationUx.exe',
    'WaaSMedicAgent.exe',
    'SIHClient.exe'
)
$script:BrushConv   = New-Object System.Windows.Media.BrushConverter
$script:ActiveTab   = 'Updates'
$script:ActiveCatId = $null
$script:BgBusy      = $false
$script:BgJobName   = ''
$script:BgState     = $null
$script:BgPS        = $null
$script:BgAsync     = $null
$script:BgTimer     = $null

$cv = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
$script:OsBuild   = if ($cv.CurrentBuildNumber) { [int]$cv.CurrentBuildNumber } else { 0 }
$script:OsProduct = if ($script:OsBuild -ge 22000) { 'Windows 11' } else { 'Windows 10' }
$script:OsVer     = if ($cv.DisplayVersion) { $cv.DisplayVersion } elseif ($cv.ReleaseId) { $cv.ReleaseId } else { '22H2' }
$script:OsEdition = if ($cv.EditionID) { $cv.EditionID } else { 'Unknown' }

# ============================================================================
# KATALOG REMOVE AI LENGKAP (GABUNGAN CTT WINUTIL v26.11.13 + WINHANCE v26.11.27)
# ============================================================================
$script:AiCategories = @(
    @{
        Id     = 'WinCopilot'
        Title  = 'Windows Copilot & Shell'
        Desc   = 'Policy Copilot HKLM/HKCU, Runtime, tombol taskbar, Ask Copilot klik-kanan, tombol keyboard & Settings.'
        Icon   = 'M12,3 L14,9 L20,11 L14,13 L12,19 L10,13 L4,11 L10,9 Z M3,3 L21,21'
        Stroke = '#DC2626'
        Items  = @(
            @{
                Id='CopilotPolicy'; Name='Disable Windows Copilot Policy (HKCU + HKLM)'; RestartExp=$true
                Desc='Matikan Windows Copilot di tingkat policy user dan mesin (Win10 22H2 & Win11).'
                Preview='REG: Policies\Microsoft\Windows\WindowsCopilot\TurnOffWindowsCopilot = 1 (HKCU & HKLM)'
                Reg=@(
                    @{ Path='HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot'; Name='TurnOffWindowsCopilot'; Type='DWord'; Val=1; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot'; Name='TurnOffWindowsCopilot'; Type='DWord'; Val=1; Orig='REMOVE' }
                )
            },
            @{
                Id='CopilotRuntime'; Name='Disable Copilot Runtime & Availability (Winhance)'; RestartExp=$false
                Desc='Blokir runtime Copilot di sistem & tandai Copilot tidak tersedia di shell Windows.'
                Preview='REG: Policies\WindowsAI\AllowCopilotRuntime=0 | Shell\Copilot\IsCopilotAvailable=0'
                Reg=@(
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Name='AllowCopilotRuntime'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKCU:\Software\Microsoft\Windows\Shell\Copilot'; Name='IsCopilotAvailable'; Type='DWord'; Val=0; Orig='REMOVE' }
                )
            },
            @{
                Id='CopilotTaskbar'; Name='Hide Copilot Taskbar, Companion, PWA Pin & Nudges (Winhance)'; RestartExp=$true
                Desc='Hilangkan tombol Copilot, Companion, PWA pin & notifikasi bujukan Copilot di taskbar.'
                Preview='REG: Explorer\Advanced -> ShowCopilotButton=0, TaskbarCompanion=0, CopilotPWAPin=0, ShowCopilotNudges=0'
                Reg=@(
                    @{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name='ShowCopilotButton'; Type='DWord'; Val=0; Orig=1 },
                    @{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name='TaskbarCompanion'; Type='DWord'; Val=0; Orig=1 },
                    @{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name='CopilotPWAPin'; Type='DWord'; Val=0; Orig=1 },
                    @{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name='ShowCopilotNudges'; Type='DWord'; Val=0; Orig='REMOVE' }
                )
            },
            @{
                Id='AskCopilotCtx'; Name='Remove "Ask Copilot" from Right-Click Context Menu (Winhance)'; RestartExp=$true
                Desc='Blokir ekstensi shell "Ask Copilot" agar tidak muncul saat klik-kanan file/folder.'
                Preview='REG: HKLM\...\Shell Extensions\Blocked\{CB3B0003-8088-4EDE-8769-8B354AB2FF8C} = ""'
                Reg=@(@{ Path='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked'; Name='{CB3B0003-8088-4EDE-8769-8B354AB2FF8C}'; Type='String'; Val=''; Orig='REMOVE' })
            },
            @{
                Id='CopilotHwKey'; Name='Disable Dedicated Copilot Hardware Key (Winhance)'; RestartExp=$false
                Desc='Nonaktifkan aksi tombol fisik Copilot pada keyboard laptop/PC baru.'
                Preview='REG: HKLM\...\Explorer\CopilotKey\SetCopilotHardwareKey = ""'
                Reg=@(@{ Path='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\CopilotKey'; Name='SetCopilotHardwareKey'; Type='String'; Val=''; Orig='REMOVE' })
            },
            @{
                Id='HideAiSettings'; Name='Hide AI Components Page in Windows Settings (CTT)'; RestartExp=$false
                Desc='Sembunyikan menu pengaturan AI Components dari aplikasi Settings Windows.'
                Preview='REG: HKLM\...\Policies\Explorer\SettingsPageVisibility -> hide:aicomponents (aman digabung)'
                Special='HideAiSettings'
            }
        )
    },
    @{
        Id     = 'RecallFabric'
        Title  = 'Recall, Click to Do & AI Privacy'
        Desc   = 'Matikan Recall snapshots, Click to Do, fitur opsional DISM Recall, service AI Fabric & izin AI.'
        Icon   = 'M2,12 C4.5,7 8,5 12,5 C16,5 19.5,7 22,12 C19.5,17 16,19 12,19 C8,19 4.5,17 2,12 Z M12,9 A3,3 0 1,0 12,15 A3,3 0 1,0 12,9 M4,4 L20,20'
        Stroke = '#7C3AED'
        Items  = @(
            @{
                Id='RecallPolicy'; Name='Disable Recall Snapshots & AI Data Analysis (Winhance)'; RestartExp=$false
                Desc='Blokir aktivasi Windows Recall, perekaman snapshot layar & analisis data AI.'
                Preview='REG: Policies\WindowsAI -> DisableAIDataAnalysis=1, AllowRecallEnablement=0, TurnOffSavingSnapshots=1'
                Reg=@(
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Name='DisableAIDataAnalysis'; Type='DWord'; Val=1; Orig='REMOVE' },
                    @{ Path='HKCU:\Software\Policies\Microsoft\Windows\WindowsAI'; Name='DisableAIDataAnalysis'; Type='DWord'; Val=1; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Name='AllowRecallEnablement'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Name='TurnOffSavingSnapshots'; Type='DWord'; Val=1; Orig='REMOVE' }
                )
            },
            @{
                Id='ClickToDo'; Name='Disable Click to Do & Recall Taskbar Pin (Winhance)'; RestartExp=$true
                Desc='Matikan overlay AI Click to Do dan hilangkan pin Recall di taskbar Windows 11.'
                Preview='REG: Policies\WindowsAI\DisableClickToDo=1 | Explorer\Advanced\RecallPin=0'
                Reg=@(
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Name='DisableClickToDo'; Type='DWord'; Val=1; Orig='REMOVE' },
                    @{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name='RecallPin'; Type='DWord'; Val=0; Orig=1 }
                )
            },
            @{
                Id='RecallFeature'; Name='Disable Windows Recall Optional Feature via DISM (CTT)'; RestartExp=$false
                Desc='Nonaktifkan fitur opsional sistem "Recall" lewat DISM (aman dilewati jika tidak ada di build Anda).'
                Preview='DISM: Disable-WindowsOptionalFeature -FeatureName Recall -Online -NoRestart'
                Special='RecallFeature'
            },
            @{
                Id='AiFabricSvc'; Name='Disable Windows AI Fabric Service / WSAIFabricSvc (CTT)'; RestartExp=$false
                Desc='Hentikan dan matikan service background WSAIFabricSvc (jika terpasang di sistem).'
                Preview='SVC: WSAIFabricSvc -> Disabled (aman dilewati jika service tidak ada di Win10/build lama)'
                Svc=@(@{ Name='WSAIFabricSvc'; Val='Disabled'; Orig='Manual' })
            },
            @{
                Id='DenyAiConsent'; Name='Deny Generative AI, System AI Models & Copilot Mic (Winhance)'; RestartExp=$false
                Desc='Tolak akses aplikasi ke Generative AI, System AI Models & mikrofon khusus Copilot/OfficeHub.'
                Preview='REG: ConsentStore\generativeAI=Deny, systemAIModels=Deny, AppPrivacy=2, Copilot Mic=Deny'
                Reg=@(
                    @{ Path='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\generativeAI'; Name='Value'; Type='String'; Val='Deny'; Orig='Allow' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy'; Name='LetAppsAccessGenerativeAI'; Type='DWord'; Val=2; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\systemAIModels'; Name='Value'; Type='String'; Val='Deny'; Orig='Allow' },
                    @{ Path='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\systemAIModels'; Name='RecordUsageData'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy'; Name='LetAppsAccessSystemAIModels'; Type='DWord'; Val=2; Orig='REMOVE' },
                    @{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone\Microsoft.Copilot_8wekyb3d8bbwe'; Name='Value'; Type='String'; Val='Deny'; Orig='Allow' },
                    @{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone\Microsoft.MicrosoftOfficeHub_8wekyb3d8bbwe'; Name='Value'; Type='String'; Val='Deny'; Orig='Allow' }
                )
            }
        )
    },
    @{
        Id     = 'EdgeAI'
        Title  = 'Microsoft Edge AI & Copilot'
        Desc   = 'Hapus tombol Copilot sidebar, baca konten halaman, AI Compose, Local AI Models, AI Themes & DevTools AI.'
        Icon   = 'M12,2 A10,10 0 1,0 12,22 A10,10 0 1,0 12,2 M2,12 H22 M12,2 C15,5.5 15,18.5 12,22 M12,2 C9,5.5 9,18.5 12,22'
        Stroke = '#2563EB'
        Items  = @(
            @{
                Id='EdgeSidebar'; Name='Disable Edge Copilot Sidebar & M365 Chat Icon (CTT + Winhance)'; RestartExp=$false
                Desc='Hilangkan sidebar Copilot, ikon chat Microsoft 365 Copilot & Web Widget di Edge.'
                Preview='REG: Policies\Microsoft\Edge -> HubsSidebarEnabled=0, Microsoft365CopilotChatIconEnabled=0, WebWidgetAllowed=0'
                Reg=@(
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='HubsSidebarEnabled'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='Microsoft365CopilotChatIconEnabled'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='WebWidgetAllowed'; Type='DWord'; Val=0; Orig='REMOVE' }
                )
            },
            @{
                Id='EdgePageCtx'; Name='Block Edge Copilot Page Context & History Sharing (Winhance)'; RestartExp=$false
                Desc='Cegah Copilot Edge membaca isi halaman web, tab Entra & riwayat browsing Anda.'
                Preview='REG: Edge -> CopilotCDPPageContext=0, CopilotPageContext=0, EdgeEntraCopilotPageContext=0, ShareBrowsingHistoryWithCopilotSearchAllowed=0'
                Reg=@(
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='CopilotCDPPageContext'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='CopilotPageContext'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='EdgeEntraCopilotPageContext'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='ShareBrowsingHistoryWithCopilotSearchAllowed'; Type='DWord'; Val=0; Orig='REMOVE' }
                )
            },
            @{
                Id='EdgeCompose'; Name='Disable Edge Inline AI Compose & AI History Search (Winhance)'; RestartExp=$false
                Desc='Matikan saran penulisan AI saat mengetik teks di web & pencarian riwayat berbasis AI.'
                Preview='REG: Policies\Microsoft\Edge -> ComposeInlineEnabled=0, EdgeHistoryAISearchEnabled=0'
                Reg=@(
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='ComposeInlineEnabled'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='EdgeHistoryAISearchEnabled'; Type='DWord'; Val=0; Orig='REMOVE' }
                )
            },
            @{
                Id='EdgeLocalAI'; Name='Disable Edge Local AI Models, Built-in APIs & DevTools AI (Winhance)'; RestartExp=$false
                Desc='Cegah Edge mengunduh model AI lokal (hemat GB storage & RAM) serta matikan API & DevTools AI.'
                Preview='REG: Edge -> GenAILocalFoundationalModelSettings=1, BuiltInAIAPIsEnabled=0, DevToolsGenAiSettings=2'
                Reg=@(
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='GenAILocalFoundationalModelSettings'; Type='DWord'; Val=1; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='BuiltInAIAPIsEnabled'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='DevToolsGenAiSettings'; Type='DWord'; Val=2; Orig='REMOVE' }
                )
            },
            @{
                Id='EdgeAiBloat'; Name='Disable Edge AI Themes, Shopping Assistant & Recommendations (CTT + Winhance)'; RestartExp=$false
                Desc='Matikan AI Generated Themes, Shopping Assistant, Collections & rekomendasi bloat Edge.'
                Preview='REG: Edge -> AIGenThemesEnabled=0, EdgeShoppingAssistantEnabled=0, ShowRecommendationsEnabled=0, EdgeCollectionsEnabled=0'
                Reg=@(
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='AIGenThemesEnabled'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='EdgeShoppingAssistantEnabled'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='ShowRecommendationsEnabled'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='EdgeCollectionsEnabled'; Type='DWord'; Val=0; Orig='REMOVE' }
                )
            },
            @{
                Id='EdgeBingNtp'; Name='Disable Edge New Tab Bing Chat, Standalone Sidebar & Rewards'; RestartExp=$false
                Desc='Hilangkan prompt Bing Chat / Copilot di New Tab Edge, Standalone Sidebar desktop & Rewards.'
                Preview='REG: Edge -> NewTabPageBingChatEnabled=0, StandaloneHubsSidebarEnabled=0, ShowMicrosoftRewards=0, EdgeSidebarCustomizeEnabled=0'
                Reg=@(
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='NewTabPageBingChatEnabled'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='StandaloneHubsSidebarEnabled'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='ShowMicrosoftRewards'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='EdgeSidebarCustomizeEnabled'; Type='DWord'; Val=0; Orig='REMOVE' }
                )
            }
        )
    },
    @{
        Id     = 'OfficeAI'
        Title  = 'Microsoft Office Copilot & AI'
        Desc   = 'Matikan Copilot di Word, Excel, PowerPoint, OneNote, Outlook, Office AI Training & Connected AI.'
        Icon   = 'M5,3 H15 L19,7 V21 H5 Z M15,3 V7 H19 M8,12 H16 M8,16 H13'
        Stroke = '#D97706'
        Items  = @(
            @{
                Id='WordCopilot'; Name='Disable Copilot in Microsoft Word (Winhance)'; RestartExp=$false
                Desc='Hilangkan ikon & panel Copilot di Microsoft Word (Office 2016/2019/2021/2024/365).'
                Preview='REG: HKCU\Software\Microsoft\Office\16.0\Word\Options\EnableCopilot = 0'
                Reg=@(@{ Path='HKCU:\Software\Microsoft\Office\16.0\Word\Options'; Name='EnableCopilot'; Type='DWord'; Val=0; Orig='REMOVE' })
            },
            @{
                Id='ExcelCopilot'; Name='Disable Copilot in Microsoft Excel (Winhance)'; RestartExp=$false
                Desc='Hilangkan ikon & panel Copilot di Microsoft Excel.'
                Preview='REG: HKCU\Software\Microsoft\Office\16.0\Excel\Options\EnableCopilot = 0'
                Reg=@(@{ Path='HKCU:\Software\Microsoft\Office\16.0\Excel\Options'; Name='EnableCopilot'; Type='DWord'; Val=0; Orig='REMOVE' })
            },
            @{
                Id='PptCopilot'; Name='Disable Copilot in Microsoft PowerPoint'; RestartExp=$false
                Desc='Hilangkan ikon & panel Copilot di Microsoft PowerPoint.'
                Preview='REG: HKCU\Software\Microsoft\Office\16.0\PowerPoint\Options\EnableCopilot = 0'
                Reg=@(@{ Path='HKCU:\Software\Microsoft\Office\16.0\PowerPoint\Options'; Name='EnableCopilot'; Type='DWord'; Val=0; Orig='REMOVE' })
            },
            @{
                Id='OneNoteOutlook'; Name='Disable Copilot in OneNote & Outlook (Winhance)'; RestartExp=$false
                Desc='Matikan Copilot, Copilot Notebooks & Skittle di OneNote serta Copilot di Outlook.'
                Preview='REG: OneNote\Options\Other -> EnableCopilot/Notebooks/Skittle=0 | Outlook\Options\General\EnableCopilot=0'
                Reg=@(
                    @{ Path='HKCU:\Software\Microsoft\Office\16.0\OneNote\Options\Other'; Name='EnableCopilot'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKCU:\Software\Microsoft\Office\16.0\OneNote\Options\Other'; Name='EnableCopilotNotebooks'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKCU:\Software\Microsoft\Office\16.0\OneNote\Options\Other'; Name='EnableCopilotSkittle'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKCU:\Software\Microsoft\Office\16.0\Outlook\Options\General'; Name='EnableCopilot'; Type='DWord'; Val=0; Orig='REMOVE' }
                )
            },
            @{
                Id='OfficeAiCloud'; Name='Disable Office AI Training, Content Safety & Connected AI (Winhance)'; RestartExp=$false
                Desc='Matikan AI training, content safety AI & layanan cloud connected experiences di seluruh Office.'
                Preview='REG: Policies\office\16.0\common\ai (training=0, safety=0) & common\privacy (connected=2, usercontent=2)'
                Reg=@(
                    @{ Path='HKCU:\Software\Policies\Microsoft\office\16.0\common\ai\training'; Name='optionalconnectedexperiencesenabled'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKCU:\Software\Policies\Microsoft\office\16.0\common\ai'; Name='contentsafetyserviceenabled'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKCU:\Software\Policies\Microsoft\office\16.0\common\privacy'; Name='controllerconnectedservicesenabled'; Type='DWord'; Val=2; Orig='REMOVE' },
                    @{ Path='HKCU:\Software\Policies\Microsoft\office\16.0\common\privacy'; Name='usercontentdisabled'; Type='DWord'; Val=2; Orig='REMOVE' }
                )
            },
            @{
                Id='OfficeCopilotGlobal'; Name='Disable Office Copilot Global Policy (HKCU/HKLM) & Publisher/Access'; RestartExp=$false
                Desc='Terapkan policy global TurnOffCopilot untuk seluruh suite Office 16.0 plus Publisher & Access.'
                Preview='REG: Policies\office\16.0\common\copilot\TurnOffCopilot=1 (HKCU+HKLM) | Publisher & Access EnableCopilot=0'
                Reg=@(
                    @{ Path='HKCU:\Software\Policies\Microsoft\office\16.0\common\copilot'; Name='TurnOffCopilot'; Type='DWord'; Val=1; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\office\16.0\common\copilot'; Name='TurnOffCopilot'; Type='DWord'; Val=1; Orig='REMOVE' },
                    @{ Path='HKCU:\Software\Microsoft\Office\16.0\Publisher\Options'; Name='EnableCopilot'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKCU:\Software\Microsoft\Office\16.0\Access\Options'; Name='EnableCopilot'; Type='DWord'; Val=0; Orig='REMOVE' }
                )
            }
        )
    },
    @{
        Id     = 'InboxAppAI'
        Title  = 'Paint, Notepad & Inbox AI'
        Desc   = 'Matikan Notepad AI/Rewrite, Paint Cocreator, Image Creator, Generative Fill, Voice AI & AI Content.'
        Icon   = 'M4,20 L8,19 L19,8 L16,5 L5,16 Z M14,7 L17,10'
        Stroke = '#059669'
        Items  = @(
            @{
                Id='NotepadAI'; Name='Disable Notepad AI / Rewrite Features (CTT + Winhance)'; RestartExp=$false
                Desc='Hilangkan fitur AI Rewrite & ringkasan AI di Windows Notepad modern.'
                Preview='REG: HKLM\SOFTWARE\Policies\WindowsNotepad\DisableAIFeatures = 1'
                Reg=@(@{ Path='HKLM:\SOFTWARE\Policies\WindowsNotepad'; Name='DisableAIFeatures'; Type='DWord'; Val=1; Orig='REMOVE' })
            },
            @{
                Id='PaintCocreator'; Name='Disable Paint Cocreator & Image Creator (Winhance)'; RestartExp=$false
                Desc='Matikan generator gambar AI Cocreator & Image Creator di Microsoft Paint.'
                Preview='REG: HKLM\SOFTWARE\Policies\Microsoft\Paint -> DisableCocreator=1, DisableImageCreator=1'
                Reg=@(
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Paint'; Name='DisableCocreator'; Type='DWord'; Val=1; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Paint'; Name='DisableImageCreator'; Type='DWord'; Val=1; Orig='REMOVE' }
                )
            },
            @{
                Id='PaintGenFill'; Name='Disable Paint Generative Fill & Remove Background (Winhance)'; RestartExp=$false
                Desc='Matikan fitur AI Generative Fill & AI Remove Background di Microsoft Paint.'
                Preview='REG: HKLM\SOFTWARE\Policies\Microsoft\Paint -> DisableGenerativeFill=1, DisableRemoveBackground=1'
                Reg=@(
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Paint'; Name='DisableGenerativeFill'; Type='DWord'; Val=1; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Paint'; Name='DisableRemoveBackground'; Type='DWord'; Val=1; Orig='REMOVE' }
                )
            },
            @{
                Id='VoiceAiContent'; Name='Disable Voice AI Activation & AI Consumer Content (Winhance)'; RestartExp=$false
                Desc='Matikan aktivasi suara untuk agen AI & konten promosi AI di akun Windows.'
                Preview='REG: SpeechOneCore\AgentActivation*=0 | CloudContent\DisableConsumerAccountStateContent=1, ConsumerFeatures=1'
                Reg=@(
                    @{ Path='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\SpeechOneCore\Settings'; Name='AgentActivationEnabled'; Type='DWord'; Val=0; Orig=1 },
                    @{ Path='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\SpeechOneCore\Settings'; Name='AgentActivationLastUsed'; Type='DWord'; Val=0; Orig=1 },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Name='DisableConsumerAccountStateContent'; Type='DWord'; Val=1; Orig='REMOVE' },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Name='DisableWindowsConsumerFeatures'; Type='DWord'; Val=1; Orig='REMOVE' }
                )
            },
            @{
                Id='SearchWidgetsAI'; Name='Disable Search Highlights, Dynamic Search & Widgets/News AI'; RestartExp=$true
                Desc='Matikan Search Highlights, berita/Widgets AI & feed MSN di taskbar Windows 10 & 11.'
                Preview='REG: Windows Search\EnableDynamicContentInWSB=0, IsDynamicSearchBoxEnabled=0 | Dsh\AllowNewsAndInterests=0 | Feeds=2'
                Reg=@(
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name='EnableDynamicContentInWSB'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings'; Name='IsDynamicSearchBoxEnabled'; Type='DWord'; Val=0; Orig=1 },
                    @{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Dsh'; Name='AllowNewsAndInterests'; Type='DWord'; Val=0; Orig='REMOVE' },
                    @{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\Feeds'; Name='ShellFeedsTaskbarViewMode'; Type='DWord'; Val=2; Orig=0 }
                )
            }
        )
    },
    @{
        Id     = 'AppxAI'
        Title  = 'Uninstall Copilot & AI Packages'
        Desc   = 'Hapus permanen paket Appx Copilot, Microsoft 365 Hub, CoreAI, Cortana & Bing AI Search.'
        Icon   = 'M4,7 H20 M10,11 V17 M14,11 V17 M6,7 L7,20 H17 L18,7 M9,7 V4 H15 V7'
        Stroke = '#111111'
        Items  = @(
            @{
                Id='PkgCopilot'; Name='Uninstall All *Copilot* Appx Packages + Winget (CTT)'; RestartExp=$false
                Desc='Hapus aplikasi Copilot (AllUsers + Provisioned + Winget jika tersedia).'
                Preview='APPX: Remove-AppxPackage -AllUsers "*Copilot*" + Provisioned + winget uninstall "Copilot"'
                Special='AppxCopilot'
            },
            @{
                Id='PkgOfficeHub'; Name='Uninstall Microsoft 365 Copilot Hub App (CTT)'; RestartExp=$false
                Desc='Hapus aplikasi UWP Microsoft.MicrosoftOfficeHub (tidak menyentuh Word/Excel/PPT desktop).'
                Preview='APPX: Remove-AppxPackage -AllUsers "Microsoft.MicrosoftOfficeHub" + Provisioned'
                Special='AppxOfficeHub'
            },
            @{
                Id='PkgCoreAI'; Name='Uninstall Windows CoreAI Package (CTT)'; RestartExp=$false
                Desc='Tandai EndOfLife & hapus paket MicrosoftWindows.Client.CoreAI (Win11 24H2+).'
                Preview='APPX: AppxAllUserStore\EndOfLife\<SID>\CoreAI + Remove-AppxPackage MicrosoftWindows.Client.CoreAI'
                Special='AppxCoreAI'
            },
            @{
                Id='PkgCortanaBing'; Name='Uninstall Cortana & Disable Bing AI Search in Start (Win10 + Win11)'; RestartExp=$true
                Desc='Hapus paket Cortana (Microsoft.549981C3F5F10) & matikan pencarian web Bing di Start Menu.'
                Preview='APPX: Remove Cortana + REG: DisableSearchBoxSuggestions=1, BingSearchEnabled=0, CortanaConsent=0'
                Special='CortanaBing'
            },
            @{
                Id='PkgBingClipchamp'; Name='Uninstall Bing Search Provider & Clipchamp AI Video Editor'; RestartExp=$false
                Desc='Hapus paket penyedia Bing Search (Microsoft.BingSearch) & editor video AI Clipchamp.'
                Preview='APPX: Remove-AppxPackage -AllUsers "Microsoft.BingSearch" & "Clipchamp.Clipchamp" + Provisioned'
                Special='AppxBingClipchamp'
            }
        )
    }
)

# ============================================================================
# HELPER FUNGSI INTI & FILE LOGGER
# ============================================================================
function Remove-EmptyRegKey([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    try {
        $item = Get-Item -LiteralPath $Path -ErrorAction Stop
        if ($item.ValueCount -eq 0 -and $item.SubKeyCount -eq 0) {
            Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        }
    } catch {}
}

function Ensure-RegKey([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -Path $Path -Force | Out-Null
    }
}

function Set-PillBadge($Pill, $Label, [string]$Text, [string]$BgHex, [string]$FgHex) {
    $Label.Text = $Text
    $Label.Foreground = $script:BrushConv.ConvertFromString($FgHex)
    $Pill.Background  = $script:BrushConv.ConvertFromString($BgHex)
}

function Initialize-FileLogger {
    try {
        if (-not (Test-Path -LiteralPath $script:LogDir)) {
            New-Item -Path $script:LogDir -ItemType Directory -Force | Out-Null
        }
        $oldLogs = Get-ChildItem -LiteralPath $script:LogDir -Filter 'wincontrol_*.log' -File -ErrorAction SilentlyContinue |
                   Sort-Object LastWriteTime -Descending | Select-Object -Skip 19
        foreach ($ol in $oldLogs) { Remove-Item -LiteralPath $ol.FullName -Force -ErrorAction SilentlyContinue }

        $utf8 = New-Object System.Text.UTF8Encoding($false)
        $fsLast = New-Object System.IO.FileStream($script:LastLogPath, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
        $script:LastWriter = New-Object System.IO.StreamWriter($fsLast, $utf8)
        $script:LastWriter.AutoFlush = $true

        $fsSess = New-Object System.IO.FileStream($script:SessLogPath, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
        $script:SessWriter = New-Object System.IO.StreamWriter($fsSess, $utf8)
        $script:SessWriter.AutoFlush = $true

        $hdr = @(
            "========================================================================",
            "WINDOWS CONTROL v4.0 - SESSION LOG",
            ("Start Time : {0}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')),
            ("User / PC  : {0} / {1}" -f $env:USERNAME, $env:COMPUTERNAME),
            ("OS         : {0} {1} (Build {2} - {3})" -f $script:OsProduct, $script:OsVer, $script:OsBuild, $script:OsEdition),
            ("Log File   : {0}" -f $script:SessLogPath),
            "========================================================================"
        )
        foreach ($h in $hdr) {
            $script:LastWriter.WriteLine($h)
            $script:SessWriter.WriteLine($h)
        }
    } catch {}
}

function Write-FileLogLine([string]$Msg, [string]$Level = '') {
    if ([string]::IsNullOrEmpty($Level)) {
        if ($Msg -match '^(ERROR|SYS_ERR)') { $Level = 'ERROR' }
        elseif ($Msg -match '(PERINGATAN|\[WARN\]|Catatan:)') { $Level = 'WARN' }
        else { $Level = 'INFO' }
    }
    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'
    $line  = "[$stamp] [$Level] $Msg"
    [System.Threading.Monitor]::Enter($script:LogLock)
    try {
        if ($script:LastWriter) { $script:LastWriter.WriteLine($line) }
        if ($script:SessWriter) { $script:SessWriter.WriteLine($line) }
    } catch {} finally {
        [System.Threading.Monitor]::Exit($script:LogLock)
    }
}

function Close-FileLogger {
    [System.Threading.Monitor]::Enter($script:LogLock)
    try {
        $endLine = ("[{0}] [INFO] === SESSION CLOSED ===" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'))
        if ($script:LastWriter) { $script:LastWriter.WriteLine($endLine); $script:LastWriter.Dispose(); $script:LastWriter = $null }
        if ($script:SessWriter) { $script:SessWriter.WriteLine($endLine); $script:SessWriter.Dispose(); $script:SessWriter = $null }
    } catch {} finally {
        [System.Threading.Monitor]::Exit($script:LogLock)
    }
}

Initialize-FileLogger

function Get-DiskStats {
    $sysRoot = ($env:SystemDrive + '\')
    $drives  = [System.IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' }
    $sysDrv  = $drives | Where-Object { $_.Name -ieq $sysRoot } | Select-Object -First 1
    $cFree   = if ($sysDrv) { [double]$sysDrv.AvailableFreeSpace } else { 0.0 }
    $cTotal  = if ($sysDrv) { [double]$sysDrv.TotalSize } else { 0.0 }
    $allFree = [double](($drives | Measure-Object -Property AvailableFreeSpace -Sum).Sum)
    return @{ SysDrive=$env:SystemDrive; SysFree=$cFree; SysTotal=$cTotal; AllFree=$allFree; DriveCount=@($drives).Count }
}

function Format-BytesHuman([double]$Bytes) {
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KB' -f ($Bytes / 1KB)) }
    return ('{0:N0} B' -f $Bytes)
}

function Restart-ExplorerSafe {
    try {
        Stop-Process -Name 'explorer' -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 600
        if (-not (Get-Process -Name 'explorer' -ErrorAction SilentlyContinue)) { Start-Process -FilePath 'explorer.exe' }
    } catch {}
}

function Broadcast-SettingChange {
    try {
        $res = [UIntPtr]::Zero
        [void][WCTL.NativeWin]::SendMessageTimeout([IntPtr]0xFFFF, 0x001A, [UIntPtr]::Zero, 'Policy', 0x0002, 800, [ref]$res)
        [void][WCTL.NativeWin]::SendMessageTimeout([IntPtr]0xFFFF, 0x001A, [UIntPtr]::Zero, 'Environment', 0x0002, 800, [ref]$res)
        [WCTL.NativeWin]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
    } catch {}
}

function Invoke-AsSystem([string]$ScriptBody) {
    $id       = [Guid]::NewGuid().ToString('N').Substring(0, 8)
    $tmpPs1   = Join-Path $env:TEMP "wctl_sys_$id.ps1"
    $tmpOut   = Join-Path $env:TEMP "wctl_out_$id.txt"
    $taskName = "WCTL_SysRunner_$id"
    $outEsc   = $tmpOut.Replace("'", "''")

    $wrapped = @"
`$ErrorActionPreference = 'Continue'
`$log = New-Object System.Collections.Generic.List[string]
try {
$ScriptBody
} catch {
    `$log.Add("SYS_ERR: " + `$_.Exception.Message)
}
`$utf8 = New-Object System.Text.UTF8Encoding(`$false)
[System.IO.File]::WriteAllLines('$outEsc', `$log, `$utf8)
"@
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($tmpPs1, $wrapped, $utf8NoBom)

    try {
        $tr = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$tmpPs1`""
        & schtasks.exe /Create /TN $taskName /TR $tr /SC ONCE /ST 00:00 /RU "NT AUTHORITY\SYSTEM" /RL HIGHEST /F 2>&1 | Out-Null
        & schtasks.exe /Run /TN $taskName 2>&1 | Out-Null
        $deadline = (Get-Date).AddSeconds(25)
        Start-Sleep -Milliseconds 350
        while ((Get-Date) -lt $deadline) {
            $t = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
            if (-not $t -or $t.State -ne 'Running') { break }
            Start-Sleep -Milliseconds 250
        }
        Start-Sleep -Milliseconds 200
    } finally {
        & schtasks.exe /Delete /TN $taskName /F 2>&1 | Out-Null
        Remove-Item -LiteralPath $tmpPs1 -Force -ErrorAction SilentlyContinue
    }

    $lines = @()
    if (Test-Path -LiteralPath $tmpOut) {
        $lines = @(Get-Content -LiteralPath $tmpOut -ErrorAction SilentlyContinue)
        Remove-Item -LiteralPath $tmpOut -Force -ErrorAction SilentlyContinue
    }
    return $lines
}

function Get-ManagedByOrgSources {
    $found = New-Object System.Collections.Generic.List[string]
    $regChecks = @(
        @{ Label = 'HKLM Policies\WindowsUpdate';            Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' },
        @{ Label = 'HKCU Policies\WindowsUpdate';            Path = 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' },
        @{ Label = 'Policies\DeliveryOptimization';          Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' },
        @{ Label = 'Policies\DriverSearching';               Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DriverSearching' },
        @{ Label = 'Policies\Device Metadata';               Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Device Metadata' },
        @{ Label = 'Policies\DataCollection (Telemetry)';    Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' },
        @{ Label = 'CurrentVersion\Policies\DataCollection'; Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection' }
    )
    foreach ($c in $regChecks) {
        if (Test-Path -LiteralPath $c.Path) {
            $item = Get-Item -LiteralPath $c.Path -ErrorAction SilentlyContinue
            if ($item -and ($item.ValueCount -gt 0 -or $item.SubKeyCount -gt 0)) { $found.Add($c.Label) }
        }
    }
    $ws = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\WindowsStore' -Name 'AutoDownload' -ErrorAction SilentlyContinue
    if ($null -ne $ws) { $found.Add('HKLM Policies\WindowsStore (AutoDownload)') }
    $wsCu = Get-ItemProperty -Path 'HKCU:\SOFTWARE\Policies\Microsoft\WindowsStore' -Name 'AutoDownload' -ErrorAction SilentlyContinue
    if ($null -ne $wsCu) { $found.Add('HKCU Policies\WindowsStore (AutoDownload)') }
    $pm = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Update' -ErrorAction SilentlyContinue
    if ($pm -and ($null -ne $pm.ExcludeWUDriversInQualityUpdate -or $null -ne $pm.DisableOSUpgrade -or $null -ne $pm.DisableUpdateService)) {
        $found.Add('PolicyManager\current\device\Update')
    }
    if (Test-Path -LiteralPath "$env:WINDIR\System32\GroupPolicy\Machine\Registry.pol") { $found.Add('Local GPO (Machine\Registry.pol)') }
    if (Test-Path -LiteralPath "$env:WINDIR\System32\GroupPolicy\User\Registry.pol")    { $found.Add('Local GPO (User\Registry.pol)') }
    return ,$found
}

# ============================================================================
# ENGINE REMOVE AI (CHECK / APPLY / RESTORE PER ITEM - WIN10 & WIN11 SAFE)
# ============================================================================
$script:AppxNameCache    = $null
$script:RecallCleanCache = $null

function Update-AiRuntimeCache([switch]$ForceRecall) {
    $names = New-Object System.Collections.Generic.List[string]
    $got = $false
    try {
        foreach ($p in (Get-AppxPackage -AllUsers -ErrorAction Stop)) {
            if ($p.Name) { $names.Add($p.Name) }
        }
        $got = $true
    } catch {}
    if (-not $got) {
        try {
            foreach ($p in (Get-AppxPackage -ErrorAction Stop)) {
                if ($p.Name) { $names.Add($p.Name) }
            }
        } catch {}
    }
    $script:AppxNameCache = $names.ToArray()

    if ($script:OsBuild -lt 26100) {
        $script:RecallCleanCache = $true
    } elseif ($null -eq $script:RecallCleanCache -or $ForceRecall) {
        try {
            $feat = Get-WindowsOptionalFeature -Online -FeatureName 'Recall' -ErrorAction Stop
            if (-not $feat) { $script:RecallCleanCache = $true }
            else { $script:RecallCleanCache = ($feat.State -eq 'Disabled' -or $feat.State -eq 'DisabledWithPayloadRemoved') }
        } catch {
            $script:RecallCleanCache = $true
        }
    }
}

function Test-AppxPatternPresent([string]$Pattern) {
    if ($null -eq $script:AppxNameCache) { Update-AiRuntimeCache }
    foreach ($n in $script:AppxNameCache) {
        if ($n -like $Pattern) { return $true }
    }
    return $false
}

function Remove-AppxPatternSafe([string]$Pattern) {
    $removed = 0
    try {
        Get-AppxPackage -AllUsers -Name $Pattern -ErrorAction Stop | ForEach-Object {
            try { Remove-AppxPackage -Package $_.PackageFullName -AllUsers -ErrorAction Stop; $removed++ } catch {}
        }
    } catch {}
    try {
        Get-AppxPackage -Name $Pattern -ErrorAction Stop | ForEach-Object {
            try { Remove-AppxPackage -Package $_.PackageFullName -ErrorAction Stop; $removed++ } catch {}
        }
    } catch {}
    try {
        Get-AppxProvisionedPackage -Online -ErrorAction Stop | Where-Object { $_.DisplayName -like $Pattern } | ForEach-Object {
            try { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction Stop | Out-Null; $removed++ } catch {}
        }
    } catch {}
    return $removed
}

function Test-AiItemClean($Item) {
    if ($Item.Special -eq 'HideAiSettings') {
        $prop = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' -Name 'SettingsPageVisibility' -ErrorAction SilentlyContinue
        if ($null -eq $prop -or [string]::IsNullOrWhiteSpace($prop.SettingsPageVisibility)) { return $false }
        return ($prop.SettingsPageVisibility -match '(^|[;:])aicomponents(;|$)')
    }
    if ($Item.Special -eq 'RecallFeature') {
        if ($null -eq $script:RecallCleanCache) { Update-AiRuntimeCache }
        return [bool]$script:RecallCleanCache
    }
    if ($Item.Special -eq 'AppxCopilot') {
        return (-not (Test-AppxPatternPresent '*Copilot*'))
    }
    if ($Item.Special -eq 'AppxOfficeHub') {
        return (-not (Test-AppxPatternPresent 'Microsoft.MicrosoftOfficeHub'))
    }
    if ($Item.Special -eq 'AppxCoreAI') {
        return (-not (Test-AppxPatternPresent 'MicrosoftWindows.Client.CoreAI'))
    }
    if ($Item.Special -eq 'CortanaBing') {
        $hasCortana = Test-AppxPatternPresent 'Microsoft.549981C3F5F10'
        $prop = Get-ItemProperty -Path 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' -Name 'DisableSearchBoxSuggestions' -ErrorAction SilentlyContinue
        $bs = if ($null -ne $prop) { $prop.DisableSearchBoxSuggestions } else { $null }
        return ((-not $hasCortana) -and ($bs -eq 1))
    }
    if ($Item.Special -eq 'AppxBingClipchamp') {
        $hasBing = Test-AppxPatternPresent 'Microsoft.BingSearch'
        $hasClip = Test-AppxPatternPresent 'Clipchamp.Clipchamp'
        return ((-not $hasBing) -and (-not $hasClip))
    }

    $checked = 0
    if ($Item.Reg) {
        foreach ($r in $Item.Reg) {
            $checked++
            $prop = Get-ItemProperty -Path $r.Path -Name $r.Name -ErrorAction SilentlyContinue
            if ($null -eq $prop) { return $false }
            $cur = $prop.($r.Name)
            if ($null -eq $cur -or "$cur" -ne "$($r.Val)") { return $false }
        }
    }
    if ($Item.Svc) {
        foreach ($s in $Item.Svc) {
            $checked++
            $svcObj = Get-Service -Name $s.Name -ErrorAction SilentlyContinue
            if (-not $svcObj) { continue }
            $startCode = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Services\$($s.Name)" -Name 'Start' -ErrorAction SilentlyContinue).Start
            $wantCode = switch ($s.Val) { 'Automatic'{2}; 'Manual'{3}; 'Disabled'{4}; default{4} }
            if ($startCode -ne $wantCode) { return $false }
        }
    }
    return ($checked -gt 0)
}

function Invoke-ApplyAiItem($Item) {
    if ($Item.Special -eq 'HideAiSettings') {
        $ep = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'
        Ensure-RegKey $ep
        $cur = (Get-ItemProperty -Path $ep -Name 'SettingsPageVisibility' -ErrorAction SilentlyContinue).SettingsPageVisibility
        if ([string]::IsNullOrWhiteSpace($cur)) {
            $newVal = 'hide:aicomponents'
        } elseif ($cur -match '(^|[;:])aicomponents(;|$)') {
            $newVal = $cur
        } elseif ($cur -like 'hide:*') {
            $newVal = "$cur;aicomponents"
        } else {
            $newVal = 'hide:aicomponents'
        }
        Set-ItemProperty -Path $ep -Name 'SettingsPageVisibility' -Value $newVal -Type String -Force -ErrorAction SilentlyContinue
        Write-UiLog "  [APPLY] SettingsPageVisibility = $newVal"
        return
    }
    if ($Item.Special -eq 'RecallFeature') {
        if ($script:OsBuild -lt 26100) {
            Write-UiLog "  [OK] Fitur opsional 'Recall' tidak ada di build OS ini (Win10/Win11 < 24H2)."
            $script:RecallCleanCache = $true
            return
        }
        $feat = $null
        try { $feat = Get-WindowsOptionalFeature -Online -FeatureName 'Recall' -ErrorAction Stop } catch {}
        if (-not $feat) {
            Write-UiLog "  [OK] Fitur opsional 'Recall' tidak ada di build OS ini (sudah bersih)."
            $script:RecallCleanCache = $true
            return
        }
        if ($feat.State -eq 'Disabled' -or $feat.State -eq 'DisabledWithPayloadRemoved') {
            Write-UiLog "  [OK] Fitur opsional 'Recall' sudah nonaktif."
            $script:RecallCleanCache = $true
            return
        }
        Write-UiLog "  [RUN] Menonaktifkan fitur opsional Recall via DISM (harap tunggu)..."
        $p = Start-Process -FilePath 'Dism.exe' -ArgumentList '/Online /Disable-Feature /FeatureName:Recall /NoRestart' -Wait -PassThru -WindowStyle Hidden
        $script:RecallCleanCache = $null
        Write-UiLog "  [APPLY] DISM Disable-Feature Recall selesai (exit code: $($p.ExitCode))."
        return
    }
    if ($Item.Special -eq 'AppxCopilot') {
        $cnt = Remove-AppxPatternSafe '*Copilot*'
        $wingetNote = 'tidak ada paket Copilot tersisa'
        if ((Get-Command 'winget.exe' -ErrorAction SilentlyContinue) -and ($cnt -gt 0 -or (Test-AppxPatternPresent '*Copilot*'))) {
            try {
                $wp = Start-Process -FilePath 'winget.exe' -ArgumentList 'uninstall -e --name "Copilot" --silent --force --accept-source-agreements' -PassThru -WindowStyle Hidden -ErrorAction Stop
                if ($wp -and (-not $wp.WaitForExit(15000))) { try { $wp.Kill() } catch {} ; $wingetNote = 'winget timeout 15d' }
                else { $wingetNote = 'cek winget selesai' }
            } catch { $wingetNote = 'winget dilewati' }
        }
        Write-UiLog "  [APPLY] Paket *Copilot* dibersihkan ($cnt operasi Appx, $wingetNote)."
        return
    }
    if ($Item.Special -eq 'AppxOfficeHub') {
        $cnt = Remove-AppxPatternSafe 'Microsoft.MicrosoftOfficeHub'
        Write-UiLog "  [APPLY] Microsoft.MicrosoftOfficeHub dibersihkan ($cnt operasi)."
        return
    }
    if ($Item.Special -eq 'AppxCoreAI') {
        $pkg = $null
        try { $pkg = Get-AppxPackage -AllUsers -Name 'MicrosoftWindows.Client.CoreAI' -ErrorAction Stop | Select-Object -First 1 } catch {}
        if (-not $pkg) {
            try { $pkg = Get-AppxPackage -Name 'MicrosoftWindows.Client.CoreAI' -ErrorAction Stop | Select-Object -First 1 } catch {}
        }
        if ($pkg -and $pkg.PackageFullName) {
            try {
                $sid = ([Security.Principal.WindowsIdentity]::GetCurrent()).User.Value
                Ensure-RegKey "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\EndOfLife\$sid\$($pkg.PackageFullName)"
            } catch {}
            $cnt = Remove-AppxPatternSafe 'MicrosoftWindows.Client.CoreAI'
            Write-UiLog "  [APPLY] MicrosoftWindows.Client.CoreAI ditandai EndOfLife & dihapus ($cnt operasi)."
        } else {
            Write-UiLog "  [OK] MicrosoftWindows.Client.CoreAI tidak terpasang di build OS ini."
        }
        return
    }
    if ($Item.Special -eq 'CortanaBing') {
        $cnt = Remove-AppxPatternSafe 'Microsoft.549981C3F5F10'
        Ensure-RegKey 'HKCU:\Software\Policies\Microsoft\Windows\Explorer'
        Ensure-RegKey 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search'
        Set-ItemProperty -Path 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' -Name 'DisableSearchBoxSuggestions' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
        Set-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' -Name 'BingSearchEnabled' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
        Set-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' -Name 'CortanaConsent' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
        Write-UiLog "  [APPLY] Cortana dihapus ($cnt operasi) & Bing Web Search di Start Menu dimatikan."
        return
    }
    if ($Item.Special -eq 'AppxBingClipchamp') {
        $c1 = Remove-AppxPatternSafe 'Microsoft.BingSearch'
        $c2 = Remove-AppxPatternSafe 'Clipchamp.Clipchamp'
        Write-UiLog "  [APPLY] Microsoft.BingSearch ($c1) & Clipchamp ($c2) dibersihkan."
        return
    }

    $warns = 0
    if ($Item.Reg) {
        foreach ($r in $Item.Reg) {
            try {
                Ensure-RegKey $r.Path
                Set-ItemProperty -Path $r.Path -Name $r.Name -Value $r.Val -Type $r.Type -Force -ErrorAction Stop
            } catch {
                $warns++
                Write-UiLog "  [WARN] REG $($r.Path)\$($r.Name) gagal: $($_.Exception.Message)"
            }
        }
    }
    if ($Item.Svc) {
        foreach ($s in $Item.Svc) {
            if (Get-Service -Name $s.Name -ErrorAction SilentlyContinue) {
                try {
                    Stop-Service -Name $s.Name -Force -ErrorAction SilentlyContinue
                    Set-Service -Name $s.Name -StartupType $s.Val -ErrorAction Stop
                } catch {
                    $warns++
                    Write-UiLog "  [WARN] SVC $($s.Name) gagal: $($_.Exception.Message)"
                }
            } else {
                Write-UiLog "  [OK] Service $($s.Name) tidak ada di build OS ini (sudah bersih)."
            }
        }
    }
    if ($warns -eq 0) { Write-UiLog "  [APPLY] $($Item.Name)" }
    else { Write-UiLog "  [APPLY] $($Item.Name) (selesai dengan $warns peringatan)" }
}

function Invoke-RestoreAiItem($Item) {
    if ($Item.Special -eq 'HideAiSettings') {
        $ep = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'
        $cur = (Get-ItemProperty -Path $ep -Name 'SettingsPageVisibility' -ErrorAction SilentlyContinue).SettingsPageVisibility
        if (-not [string]::IsNullOrWhiteSpace($cur) -and $cur -like 'hide:*') {
            $pages = @($cur.Substring(5) -split ';' | Where-Object { $_ -and ($_ -ine 'aicomponents') })
            if ($pages.Count -eq 0) {
                Remove-ItemProperty -Path $ep -Name 'SettingsPageVisibility' -ErrorAction SilentlyContinue
                Remove-EmptyRegKey $ep
            } else {
                Set-ItemProperty -Path $ep -Name 'SettingsPageVisibility' -Value ('hide:' + ($pages -join ';')) -Type String -Force -ErrorAction SilentlyContinue
            }
        }
        Write-UiLog "  [RESTORE] Halaman AI Components di Settings dikembalikan."
        return
    }
    if ($Item.Special -eq 'RecallFeature') {
        Write-UiLog "  [INFO] Untuk mengaktifkan ulang Recall: Enable-WindowsOptionalFeature -Online -FeatureName Recall."
        return
    }
    if ($Item.Special -in @('AppxCopilot','AppxOfficeHub','AppxCoreAI','AppxBingClipchamp')) {
        Write-UiLog "  [INFO] Paket Appx yang sudah di-uninstall dapat dipasang ulang melalui Microsoft Store."
        return
    }
    if ($Item.Special -eq 'CortanaBing') {
        Remove-ItemProperty -Path 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' -Name 'DisableSearchBoxSuggestions' -ErrorAction SilentlyContinue
        Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' -Name 'BingSearchEnabled','CortanaConsent' -ErrorAction SilentlyContinue
        Write-UiLog "  [RESTORE] Bing Web Search di Start Menu dikembalikan ke default."
        return
    }

    $warns = 0
    if ($Item.Reg) {
        foreach ($r in $Item.Reg) {
            try {
                if ($r.Orig -eq 'REMOVE') {
                    if (Test-Path -LiteralPath $r.Path) {
                        Remove-ItemProperty -Path $r.Path -Name $r.Name -ErrorAction SilentlyContinue
                        Remove-EmptyRegKey $r.Path
                    }
                } else {
                    Ensure-RegKey $r.Path
                    Set-ItemProperty -Path $r.Path -Name $r.Name -Value $r.Orig -Type $r.Type -Force -ErrorAction Stop
                }
            } catch {
                $warns++
                Write-UiLog "  [WARN] RESTORE REG $($r.Path)\$($r.Name) gagal: $($_.Exception.Message)"
            }
        }
    }
    if ($Item.Svc) {
        foreach ($s in $Item.Svc) {
            if (Get-Service -Name $s.Name -ErrorAction SilentlyContinue) {
                try { Set-Service -Name $s.Name -StartupType $s.Orig -ErrorAction Stop }
                catch { $warns++; Write-UiLog "  [WARN] RESTORE SVC $($s.Name) gagal: $($_.Exception.Message)" }
            }
        }
    }
    if ($warns -eq 0) { Write-UiLog "  [RESTORE] $($Item.Name)" }
    else { Write-UiLog "  [RESTORE] $($Item.Name) (selesai dengan $warns peringatan)" }
}

# ============================================================================
# ENGINE OPTIMIZE WINDOWS SECURITY (DEFENDER TETAP AKTIF, CPU & RAM RINGAN)
# ============================================================================
function Get-DefenderRuntimeInfo {
    $info = @{ ServiceRunning=$false; RealTimeOn=$false; TamperOn=$false; Prefs=$null }
    try {
        $svc = Get-Service -Name 'WinDefend' -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -eq 'Running') { $info.ServiceRunning = $true }
        $st = Get-MpComputerStatus -ErrorAction Stop
        if ($st) {
            $info.RealTimeOn = [bool]$st.RealTimeProtectionEnabled
            $info.TamperOn   = [bool]$st.IsTamperProtected
        }
        $info.Prefs = Get-MpPreference -ErrorAction Stop
    } catch {}
    return $info
}

$script:MpPrefValidParams = $null

function Invoke-MpPrefSafe([hashtable]$Params) {
    if ($null -eq $script:MpPrefValidParams) {
        $script:MpPrefValidParams = @{}
        try {
            $cmd = Get-Command Set-MpPreference -ErrorAction Stop
            foreach ($k in $cmd.Parameters.Keys) { $script:MpPrefValidParams[$k] = $true }
        } catch {}
    }
    if ($script:MpPrefValidParams.Count -eq 0) { return $false }

    $supported = @{}
    foreach ($k in $Params.Keys) {
        if ($script:MpPrefValidParams.ContainsKey($k)) { $supported[$k] = $Params[$k] }
    }
    if ($supported.Count -eq 0) { return $false }

    try {
        Set-MpPreference @supported -ErrorAction Stop
        return $true
    } catch {
        # Fallback per-parameter agar 1 parameter yang diblokir Tamper/OS tidak menggagalkan parameter lain
        $applied = 0
        foreach ($k in $supported.Keys) {
            try {
                $one = @{ $k = $supported[$k] }
                Set-MpPreference @one -ErrorAction Stop
                $applied++
            } catch {}
        }
        return ($applied -gt 0)
    }
}

function Invoke-SecCpuThrottle {
    $scanPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Scan'
    Ensure-RegKey $scanPol
    Set-ItemProperty -Path $scanPol -Name 'AvgCPULoadFactor'              -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $scanPol -Name 'DisableCpuThrottleOnIdleScans' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $scanPol -Name 'ThrottleForScheduledScanOnly'  -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue

    $okOther = Invoke-MpPrefSafe @{
        EnableLowCpuPriority          = $true
        ThrottleForScheduledScanOnly  = $false
        DisableCpuThrottleOnIdleScans = $false
        EnableFullScanOnBatteryPower  = $false
    }
    $okCpu1 = Invoke-MpPrefSafe @{ ScanAvgCPULoadFactor = 1 }
    if ($okCpu1) {
        Write-UiLog "  [OK] CPU Defender disetel ke 1% + Low CPU Priority aktif untuk semua scan (Real-Time Protection tetap ON)."
    } elseif ($okOther) {
        $okCpu5 = Invoke-MpPrefSafe @{ ScanAvgCPULoadFactor = 5 }
        if ($okCpu5) {
            Write-UiLog "  [OK] Policy CPU disetel 1% (mesin Defender aktif di batas minimum resmi 5%) + Low CPU Priority aktif."
        } else {
            Write-UiLog "  [POLICY] Policy limit CPU Defender 1% disimpan ke Registry + Low CPU Priority aktif."
        }
    } else {
        Write-UiLog "  [POLICY] Policy limit CPU Defender 1% disimpan ke Registry (aktif otomatis saat WinDefend berjalan)."
    }
}

function Restore-SecCpuThrottle {
    $scanPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Scan'
    if (Test-Path $scanPol) {
        Remove-ItemProperty -Path $scanPol -Name 'AvgCPULoadFactor','DisableCpuThrottleOnIdleScans','ThrottleForScheduledScanOnly' -ErrorAction SilentlyContinue
        Remove-EmptyRegKey $scanPol
    }
    [void](Invoke-MpPrefSafe @{
        ScanAvgCPULoadFactor          = 50
        EnableLowCpuPriority          = $false
        ThrottleForScheduledScanOnly  = $true
        DisableCpuThrottleOnIdleScans = $true
    })
    Write-UiLog "  [RESTORE] CPU throttling Defender dikembalikan ke default (50%)."
}

function Invoke-SecIdleSchedule {
    $scanPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Scan'
    Ensure-RegKey $scanPol
    Set-ItemProperty -Path $scanPol -Name 'ScanOnlyIfIdleEnabled'   -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $scanPol -Name 'DisableCatchupFullScan'  -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $scanPol -Name 'DisableCatchupQuickScan' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $scanPol -Name 'PurgeItemsAfterDelay'    -Value 7 -Type DWord -Force -ErrorAction SilentlyContinue

    $ok = Invoke-MpPrefSafe @{
        ScanOnlyIfIdleEnabled    = $true
        DisableCatchupFullScan   = $true
        DisableCatchupQuickScan  = $true
        ScanPurgeItemsAfterDelay = 7
    }

    $taskFixed = 0
    try {
        $tasks = @(Get-ScheduledTask -TaskPath '\Microsoft\Windows\Windows Defender\*' -ErrorAction SilentlyContinue)
        foreach ($t in $tasks) {
            try {
                $t.Settings.RunOnlyIfIdle = $true
                $t.Settings.IdleSettings.IdleDuration = 'PT15M'
                $t.Settings.IdleSettings.StopOnIdleEnd = $true
                $t.Settings.DisallowStartIfOnBatteries = $true
                $t.Settings.StopIfGoingOnBatteries = $true
                Set-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -Settings $t.Settings -ErrorAction Stop | Out-Null
                $taskFixed++
            } catch {}
        }
    } catch {}

    if ($ok) { Write-UiLog "  [OK] Catch-up Scan dimatikan & $taskFixed Scheduled Task Defender dikunci Idle-Only (anti CPU spike saat boot/kerja)." }
    else     { Write-UiLog "  [POLICY] Policy Idle-Only & anti Catch-up Scan disimpan ($taskFixed task diatur Idle-Only)." }
}

function Restore-SecIdleSchedule {
    $scanPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Scan'
    if (Test-Path $scanPol) {
        Remove-ItemProperty -Path $scanPol -Name 'ScanOnlyIfIdleEnabled','DisableCatchupFullScan','DisableCatchupQuickScan','PurgeItemsAfterDelay' -ErrorAction SilentlyContinue
        Remove-EmptyRegKey $scanPol
    }
    [void](Invoke-MpPrefSafe @{
        ScanOnlyIfIdleEnabled    = $true
        DisableCatchupFullScan   = $false
        DisableCatchupQuickScan  = $false
        ScanPurgeItemsAfterDelay = 15
    })
    Write-UiLog "  [RESTORE] Jadwal Catch-up & Scan Defender dikembalikan ke default."
}

function Invoke-SecLightScan {
    $scanPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Scan'
    Ensure-RegKey $scanPol
    Set-ItemProperty -Path $scanPol -Name 'DisableArchiveScanning'                        -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $scanPol -Name 'DisableEmailScanning'                          -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $scanPol -Name 'DisableRemovableDriveScanning'                 -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $scanPol -Name 'DisableScanningMappedNetworkDrivesForFullScan' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $scanPol -Name 'DisableScanningNetworkFiles'                   -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue

    $ok = Invoke-MpPrefSafe @{
        DisableArchiveScanning                        = $true
        DisableEmailScanning                          = $true
        DisableRemovableDriveScanning                 = $true
        DisableScanningMappedNetworkDrivesForFullScan = $true
        DisableScanningNetworkFiles                   = $true
    }
    if ($ok) { Write-UiLog "  [OK] Background scan Arsip (.zip/.iso), Email, USB & Network dimatikan (hemat RAM; Real-Time tetap scan file saat dibuka)." }
    else     { Write-UiLog "  [POLICY] Policy Light Scan Scope (hemat RAM) disimpan ke Registry." }
}

function Restore-SecLightScan {
    $scanPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Scan'
    if (Test-Path $scanPol) {
        Remove-ItemProperty -Path $scanPol -Name 'DisableArchiveScanning','DisableEmailScanning','DisableRemovableDriveScanning','DisableScanningMappedNetworkDrivesForFullScan','DisableScanningNetworkFiles' -ErrorAction SilentlyContinue
        Remove-EmptyRegKey $scanPol
    }
    [void](Invoke-MpPrefSafe @{
        DisableArchiveScanning                        = $false
        DisableEmailScanning                          = $false
        DisableRemovableDriveScanning                 = $false
        DisableScanningMappedNetworkDrivesForFullScan = $false
        DisableScanningNetworkFiles                   = $false
    })
    Write-UiLog "  [RESTORE] Cakupan scan Arsip/Email/USB/Network dikembalikan ke default."
}

function Invoke-SecTelemetry {
    $spyPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Spynet'
    $repPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Reporting'
    Ensure-RegKey $spyPol; Ensure-RegKey $repPol
    Set-ItemProperty -Path $spyPol -Name 'SubmitSamplesConsent'       -Value 2 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $repPol -Name 'DisableGenericRePorts'      -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $repPol -Name 'DisableEnhancedNotifications' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue

    $ok = Invoke-MpPrefSafe @{
        SubmitSamplesConsent                  = 2
        DisableNetworkProtectionPerfTelemetry = $true
    }
    if ($ok) { Write-UiLog "  [OK] Upload sampel otomatis & telemetri performa Defender dimatikan (proteksi lokal & signature tetap aktif)." }
    else     { Write-UiLog "  [POLICY] Policy anti-upload sampel & telemetri Defender disimpan ke Registry." }
}

function Restore-SecTelemetry {
    $spyPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Spynet'
    $repPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Reporting'
    if (Test-Path $spyPol) { Remove-ItemProperty -Path $spyPol -Name 'SubmitSamplesConsent' -ErrorAction SilentlyContinue; Remove-EmptyRegKey $spyPol }
    if (Test-Path $repPol) { Remove-ItemProperty -Path $repPol -Name 'DisableGenericRePorts','DisableEnhancedNotifications' -ErrorAction SilentlyContinue; Remove-EmptyRegKey $repPol }
    [void](Invoke-MpPrefSafe @{
        SubmitSamplesConsent                  = 1
        DisableNetworkProtectionPerfTelemetry = $false
    })
    Write-UiLog "  [RESTORE] Pengaturan sampel & telemetri Defender dikembalikan ke default."
}

function Invoke-SecTrimCache {
    $base = Join-Path $env:ProgramData 'Microsoft\Windows Defender'
    $targets = @(
        (Join-Path $base 'Scans\History\Service'),
        (Join-Path $base 'Scans\History\Results\Resource'),
        (Join-Path $base 'Scans\History\Results\Quick'),
        (Join-Path $base 'Support')
    )
    $freed = 0.0; $files = 0
    foreach ($t in $targets) {
        if (-not (Test-Path -LiteralPath $t)) { continue }
        Get-ChildItem -LiteralPath $t -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                $sz = $_.Length
                Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop
                $freed += $sz; $files++
            } catch {}
        }
    }
    Write-UiLog ("  [TRIM] Cache & history lama Windows Defender dibersihkan: {0} file ({1})." -f $files, (Format-BytesHuman $freed))
}

function Invoke-SecDisableVbs {
    $dg   = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard'
    $hvci = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity'
    Ensure-RegKey $dg; Ensure-RegKey $hvci
    Set-ItemProperty -Path $dg   -Name 'EnableVirtualizationBasedSecurity' -Value 0 -Type DWord -Force
    Set-ItemProperty -Path $dg   -Name 'RequirePlatformSecurityFeatures'   -Value 0 -Type DWord -Force
    Set-ItemProperty -Path $dg   -Name 'Locked'                            -Value 0 -Type DWord -Force
    Set-ItemProperty -Path $hvci -Name 'Enabled'                           -Value 0 -Type DWord -Force
    Set-ItemProperty -Path $hvci -Name 'Locked'                            -Value 0 -Type DWord -Force
    Set-ItemProperty -Path $hvci -Name 'WasEnabledBy'                      -Value 0 -Type DWord -Force
    Write-UiLog "  [OK] Core Isolation (VBS & Memory Integrity / HVCI) dimatikan (hemat 5-15% CPU & RAM kernel; Restart PC 1x agar berlaku)."
}

function Restore-SecVbs {
    $dg   = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard'
    $hvci = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity'
    Ensure-RegKey $dg; Ensure-RegKey $hvci
    Set-ItemProperty -Path $dg   -Name 'EnableVirtualizationBasedSecurity' -Value 1 -Type DWord -Force
    Set-ItemProperty -Path $dg   -Name 'RequirePlatformSecurityFeatures'   -Value 1 -Type DWord -Force
    Remove-ItemProperty -Path $dg -Name 'Locked' -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $hvci -Name 'Enabled'                           -Value 1 -Type DWord -Force
    Remove-ItemProperty -Path $hvci -Name 'Locked' -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $hvci -Name 'WasEnabledBy'                      -Value 2 -Type DWord -Force
    Write-UiLog "  [RESTORE] Core Isolation (VBS & Memory Integrity / HVCI) diaktifkan kembali (Restart PC 1x agar berlaku)."
}

# ============================================================================
# TAMPILAN WPF (MINIMALIST LIGHT BENTO UI - 5 TABS)
# ============================================================================
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Windows Control v4.0" Height="755" Width="835"
        MinHeight="650" MinWidth="765"
        WindowStartupLocation="CenterScreen" ResizeMode="CanResize"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display"
        TextOptions.TextRenderingMode="ClearType"
        RenderOptions.ClearTypeHint="Enabled"
        Background="#F4F4F6" Foreground="#111111" FontFamily="Segoe UI">
    <Window.Resources>
        <LinearGradientBrush x:Key="CardBorderBrush" StartPoint="0,0" EndPoint="0,1">
            <GradientStop Color="#EAEAEE" Offset="0"/>
            <GradientStop Color="#DDDDE4" Offset="1"/>
        </LinearGradientBrush>

        <Style x:Key="PrimaryPillBtn" TargetType="Button">
            <Setter Property="Background" Value="#111111"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="11.5"/>
            <Setter Property="Padding" Value="14,6"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="14" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.84"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.72"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.38"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="SecondaryPillBtn" TargetType="Button">
            <Setter Property="Background" Value="#F1F1F4"/>
            <Setter Property="Foreground" Value="#27272A"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="11.5"/>
            <Setter Property="Padding" Value="12,6"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="14" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#E4E4E8"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#D4D4D8"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.4"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="TabPillBtn" TargetType="Button">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#52525B"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="11.2"/>
            <Setter Property="Padding" Value="11,5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="13" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.88"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.4"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="GhostBtn" TargetType="Button">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#71717A"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="10.5"/>
            <Setter Property="Padding" Value="8,2"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="8" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#F1F1F4"/>
                                <Setter Property="Foreground" Value="#111111"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="BentoCard" TargetType="Border">
            <Setter Property="Background" Value="#FFFFFF"/>
            <Setter Property="BorderBrush" Value="{StaticResource CardBorderBrush}"/>
            <Setter Property="BorderThickness" Value="1,1,1,2"/>
            <Setter Property="CornerRadius" Value="18"/>
            <Setter Property="Padding" Value="15,12"/>
            <Setter Property="Margin" Value="5"/>
            <Setter Property="SnapsToDevicePixels" Value="True"/>
        </Style>

        <Style x:Key="InteractiveCard" TargetType="Border" BasedOn="{StaticResource BentoCard}">
            <Setter Property="Cursor" Value="Hand"/>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="BorderBrush" Value="#A1A1AA"/>
                    <Setter Property="Background" Value="#FCFCFD"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style x:Key="StatusPill" TargetType="Border">
            <Setter Property="Background" Value="#F4F4F5"/>
            <Setter Property="CornerRadius" Value="10"/>
            <Setter Property="Padding" Value="8,3"/>
            <Setter Property="VerticalAlignment" Value="Center"/>
        </Style>

        <Style x:Key="IconPath" TargetType="Path">
            <Setter Property="Stroke" Value="#52525B"/>
            <Setter Property="StrokeThickness" Value="1.6"/>
            <Setter Property="StrokeStartLineCap" Value="Round"/>
            <Setter Property="StrokeEndLineCap" Value="Round"/>
            <Setter Property="StrokeLineJoin" Value="Round"/>
            <Setter Property="Stretch" Value="Uniform"/>
            <Setter Property="Width" Value="21"/>
            <Setter Property="Height" Value="21"/>
            <Setter Property="HorizontalAlignment" Value="Left"/>
            <Setter Property="VerticalAlignment" Value="Center"/>
        </Style>
    </Window.Resources>

    <Grid Margin="20,14,20,16">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="108"/>
        </Grid.RowDefinitions>

        <!-- TOP BAR: OS PILL | 4-TAB PILL SWITCHER | REFRESH -->
        <Grid Grid.Row="0" Margin="5,0,5,10">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <Border Grid.Column="0" HorizontalAlignment="Left" Background="#FFFFFF" BorderBrush="{StaticResource CardBorderBrush}" BorderThickness="1,1,1,2" CornerRadius="14" Padding="10,5" VerticalAlignment="Center">
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <Ellipse Width="7" Height="7" Fill="#10B981" Margin="0,0,6,0" VerticalAlignment="Center"/>
                    <TextBlock x:Name="OsInfoText" Text="Detecting..." FontSize="11" FontWeight="SemiBold" Foreground="#52525B" VerticalAlignment="Center"/>
                </StackPanel>
            </Border>

            <!-- 5-TAB PILL SWITCHER -->
            <Border Grid.Column="1" Background="#E6E6EC" CornerRadius="16" Padding="3" VerticalAlignment="Center">
                <StackPanel Orientation="Horizontal">
                    <Button x:Name="TabUpdatesBtn"  Content="Updates"   Style="{StaticResource TabPillBtn}" Background="#111111" Foreground="#FFFFFF" Margin="0,0,2,0"/>
                    <Button x:Name="TabCleaningBtn" Content="Cleaning"  Style="{StaticResource TabPillBtn}" Margin="0,0,2,0"/>
                    <Button x:Name="TabRepairBtn"   Content="Repair"    Style="{StaticResource TabPillBtn}" Margin="0,0,2,0"/>
                    <Button x:Name="TabSecurityBtn" Content="Security"  Style="{StaticResource TabPillBtn}" Margin="0,0,2,0"/>
                    <Button x:Name="TabRemoveAiBtn" Content="Remove AI" Style="{StaticResource TabPillBtn}"/>
                </StackPanel>
            </Border>

            <Button Grid.Column="2" x:Name="RefreshBtn" HorizontalAlignment="Right" VerticalAlignment="Center" Cursor="Hand"
                    Background="#FFFFFF" BorderBrush="{StaticResource CardBorderBrush}" BorderThickness="1,1,1,2" Padding="12,5">
                <Button.Template>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="14" Padding="{TemplateBinding Padding}">
                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                <Path Data="M20,12 A8,8 0 1,1 17.5,6.2 L20,8.5 M20,4 V8.5 H15.5"
                                      Stroke="#18181B" StrokeThickness="1.7" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"
                                      Stretch="Uniform" Width="13" Height="13" Margin="0,0,6,0"/>
                                <TextBlock Text="Refresh" FontSize="11.5" FontWeight="SemiBold" Foreground="#18181B"/>
                            </StackPanel>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#F8F8FA"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.4"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Button.Template>
            </Button>
        </Grid>

        <!-- HERO GREETING + CONTEXTUAL 1-CLICK ACTIONS -->
        <DockPanel Grid.Row="1" Margin="7,0,7,8">
            <StackPanel DockPanel.Dock="Left">
                <TextBlock x:Name="GreetingText" Text="Hi User," FontSize="15" FontWeight="SemiBold" Foreground="#71717A"/>
                <TextBlock x:Name="HeroTitleText" Text="Windows Update Control" FontSize="22" FontWeight="Bold" Foreground="#111111" Margin="0,-2,0,0"/>
            </StackPanel>
            <StackPanel x:Name="SecHeroActions" Orientation="Horizontal" DockPanel.Dock="Right" HorizontalAlignment="Right" VerticalAlignment="Bottom" Visibility="Collapsed">
                <Button x:Name="BtnSecOptAll" Content="Optimize All (Safe)" Style="{StaticResource PrimaryPillBtn}" Background="#059669" Padding="15,7" Margin="0,0,7,0"/>
                <Button x:Name="BtnSecDefAll" Content="Restore Default" Style="{StaticResource SecondaryPillBtn}" Padding="13,7"/>
            </StackPanel>
            <StackPanel x:Name="AiHeroActions" Orientation="Horizontal" DockPanel.Dock="Right" HorizontalAlignment="Right" VerticalAlignment="Bottom" Visibility="Collapsed">
                <Button x:Name="BtnNukeAllAi" Content="Remove All AI (33 Items)" Style="{StaticResource PrimaryPillBtn}" Background="#DC2626" Padding="15,7" Margin="0,0,7,0"/>
                <Button x:Name="BtnRestoreAllAi" Content="Restore Policies" Style="{StaticResource SecondaryPillBtn}" Padding="13,7"/>
            </StackPanel>
        </DockPanel>

        <!-- CONTENT AREA (5 SWITCHABLE VIEWS) -->
        <Grid Grid.Row="2" Margin="0,0,0,8">
            <!-- ============================================================ -->
            <!-- VIEW 1: UPDATES                                              -->
            <!-- ============================================================ -->
            <ScrollViewer x:Name="UpdatesView" VerticalScrollBarVisibility="Auto" Visibility="Visible">
                <UniformGrid Columns="2" VerticalAlignment="Top">
                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}" Stroke="#059669"
                                      Data="M12,2 L4,5.5 V11 C4,16.2 7.4,20.2 12,22 C16.6,20.2 20,16.2 20,11 V5.5 Z M9,12 L11,14 L15,10"/>
                                <Border x:Name="SecPill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="SecBadge" Text="..." FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="Security Only" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="CTT WinUtil preset. Tunda feature 365 hari, security 4 hari, blokir driver WU &amp; notif install." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnSecApply" Content="Apply" Style="{StaticResource PrimaryPillBtn}" Margin="0,0,7,0"/>
                                <Button x:Name="BtnSecReset" Content="Reset" Style="{StaticResource SecondaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}"
                                      Data="M12,2 A10,10 0 1,0 12,22 A10,10 0 1,0 12,2 M9.5,8.5 V15.5 M14.5,8.5 V15.5"/>
                                <Border x:Name="PausePill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="PauseBadge" Text="..." FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="Pause &amp; Manual Update" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Tunda 20 tahun, atau Manual Only agar Windows tidak cek/download otomatis sampai Anda klik Check for updates." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnPause"     Content="Pause 20Y"   Style="{StaticResource PrimaryPillBtn}" Margin="0,0,6,0"/>
                                <Button x:Name="BtnManualUpd" Content="Manual Only" Style="{StaticResource SecondaryPillBtn}" Margin="0,0,6,0"/>
                                <Button x:Name="BtnUnpause"   Content="Resume"      Style="{StaticResource SecondaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}" Stroke="#DC2626"
                                      Data="M8,11 V7.5 A4,4 0 0,1 16,7.5 V11 M5,11 H19 A2,2 0 0,1 21,13 V19 A2,2 0 0,1 19,21 H5 A2,2 0 0,1 3,19 V13 A2,2 0 0,1 5,11 Z"/>
                                <Border x:Name="BlockPill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="BlockBadge" Text="..." FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="Hard Block" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Blokir total OS Update (WSUS Class Routing, Pause 20Y, Task &amp; Medic Lock) - MS Store tetap lancar." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnHardBlock" Content="Hard Block" Style="{StaticResource PrimaryPillBtn}" Background="#DC2626" Margin="0,0,7,0"/>
                                <Button x:Name="BtnHardUnblock" Content="Unblock" Style="{StaticResource SecondaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}"
                                      Data="M7,7 H17 V17 H7 Z M10,10 H14 V14 H10 Z M9,3 V7 M15,3 V7 M9,17 V21 M15,17 V21 M3,9 H7 M3,15 H7 M17,9 H21 M17,15 H21"/>
                                <Border x:Name="DriverPill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="DriverBadge" Text="..." FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="Driver Updates" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Blokir instalasi driver &amp; metadata hardware otomatis lewat Windows Update." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnDisableDriver" Content="Disable" Style="{StaticResource PrimaryPillBtn}" Margin="0,0,7,0"/>
                                <Button x:Name="BtnEnableDriver" Content="Enable" Style="{StaticResource SecondaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}"
                                      Data="M12,2 A10,10 0 1,0 12,22 A10,10 0 1,0 12,2 M12,6.5 A5.5,5.5 0 1,0 12,17.5 A5.5,5.5 0 1,0 12,6.5 M12,10.5 A1.5,1.5 0 1,0 12,13.5 A1.5,1.5 0 1,0 12,10.5"/>
                                <Border x:Name="TargetPill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="TargetBadge" Text="..." FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="Target Release" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Kunci versi mayor Windows agar tidak dipaksa upgrade (format: 2 angka + H + 1 angka)." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal" VerticalAlignment="Center">
                                <Border Background="#F4F4F5" BorderBrush="#E4E4E7" BorderThickness="1" CornerRadius="13" Padding="6,1" Margin="0,0,7,0">
                                    <TextBox x:Name="TargetVerBox" Width="46" Height="22" MaxLength="4" CharacterCasing="Upper"
                                             ToolTip="Format: 2 angka + H + 1 angka (contoh: 24H2, 25H2)"
                                             VerticalContentAlignment="Center" HorizontalContentAlignment="Center"
                                             Background="Transparent" Foreground="#111111" BorderThickness="0" FontWeight="Bold" FontSize="11.5"/>
                                </Border>
                                <Button x:Name="BtnTargetLock" Content="Lock" Style="{StaticResource PrimaryPillBtn}" Margin="0,0,7,0"/>
                                <Button x:Name="BtnTargetReset" Content="Reset" Style="{StaticResource SecondaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}"
                                      Data="M4,12 A8,8 0 1,0 6.5,6.2 L4,8.5 M4,4 V8.5 H8.5"/>
                                <Border x:Name="OrgPill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="OrgBadge" Text="..." FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="Factory Reset" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Reset semua modul ke default asli Windows &amp; hapus banner 'Managed by Org'." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <DockPanel Grid.Row="2" VerticalAlignment="Center">
                                <Button x:Name="BtnFactoryReset" Content="Reset All" Style="{StaticResource PrimaryPillBtn}" DockPanel.Dock="Left" Margin="0,0,10,0"/>
                                <CheckBox x:Name="ChkDeepPolicy" IsChecked="True" Foreground="#71717A" FontSize="10.5" VerticalAlignment="Center" VerticalContentAlignment="Center"
                                          Content="Deep GPO &amp; Telemetry" ToolTip="Hapus juga Policy Telemetry (DataCollection) dan Local GPO (Registry.pol)"/>
                            </DockPanel>
                        </Grid>
                    </Border>
                </UniformGrid>
            </ScrollViewer>

            <!-- ============================================================ -->
            <!-- VIEW 2: CLEANING                                             -->
            <!-- ============================================================ -->
            <ScrollViewer x:Name="CleaningView" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
                <StackPanel>
                    <UniformGrid Columns="3">
                        <Border Style="{StaticResource BentoCard}" Padding="15,12">
                            <StackPanel>
                                <TextBlock x:Name="StatSysLabel" Text="SYSTEM DRIVE FREE" FontSize="10" FontWeight="Bold" Foreground="#A1A1AA"/>
                                <TextBlock x:Name="StatSysFree" Text="-- GB" FontSize="20" FontWeight="Bold" Foreground="#111111" Margin="0,4,0,1"/>
                                <TextBlock x:Name="StatSysSub" Text="Checking drive..." FontSize="11" Foreground="#71717A"/>
                            </StackPanel>
                        </Border>
                        <Border Style="{StaticResource BentoCard}" Padding="15,12">
                            <StackPanel>
                                <TextBlock Text="ALL DRIVES FREE" FontSize="10" FontWeight="Bold" Foreground="#A1A1AA"/>
                                <TextBlock x:Name="StatAllFree" Text="-- GB" FontSize="20" FontWeight="Bold" Foreground="#111111" Margin="0,4,0,1"/>
                                <TextBlock x:Name="StatAllSub" Text="Fixed drives" FontSize="11" Foreground="#71717A"/>
                            </StackPanel>
                        </Border>
                        <Border Style="{StaticResource BentoCard}" Padding="15,12">
                            <StackPanel>
                                <TextBlock Text="SPACE FREED" FontSize="10" FontWeight="Bold" Foreground="#A1A1AA"/>
                                <TextBlock x:Name="StatFreedVal" Text="Ready" FontSize="20" FontWeight="Bold" Foreground="#059669" Margin="0,4,0,1"/>
                                <TextBlock x:Name="StatFreedSub" Text="Run deep clean to measure" FontSize="11" Foreground="#71717A"/>
                            </StackPanel>
                        </Border>
                    </UniformGrid>

                    <Border Style="{StaticResource BentoCard}" Padding="20,16">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}" Stroke="#111111"
                                      Data="M12,3 L14,8.5 L19.5,10.5 L14,12.5 L12,18 L10,12.5 L4.5,10.5 L10,8.5 Z M19,3 L19.8,5.2 L22,6 L19.8,6.8 L19,9 L18.2,6.8 L16,6 L18.2,5.2 Z"/>
                                <Border x:Name="CleanPill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="CleanBadge" Text="Idle" FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,10,0,12">
                                <TextBlock Text="Windows Deep Cleaner" FontSize="16" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Satu klik menjalankan 7 tahap pembersihan otomatis (Temp, Cache WU, Dump &amp; Logs, Recycle Bin, Disk Cleanup, hingga WinSxS) secara aman di background." FontSize="11.5" Foreground="#71717A" Margin="0,3,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <Border Grid.Row="2" Background="#F8F8FA" BorderBrush="#ECECF0" BorderThickness="1" CornerRadius="14" Padding="14,11" Margin="0,0,0,14">
                                <UniformGrid Columns="2">
                                    <StackPanel Orientation="Horizontal" Margin="0,3,10,3">
                                        <Ellipse x:Name="StepDot1" Width="8" Height="8" Fill="#D4D4D8" Margin="0,0,8,0" VerticalAlignment="Center"/>
                                        <TextBlock x:Name="StepLbl1" Text="1. Pause sementara service update" FontSize="11" Foreground="#52525B"/>
                                    </StackPanel>
                                    <StackPanel Orientation="Horizontal" Margin="0,3,0,3">
                                        <Ellipse x:Name="StepDot2" Width="8" Height="8" Fill="#D4D4D8" Margin="0,0,8,0" VerticalAlignment="Center"/>
                                        <TextBlock x:Name="StepLbl2" Text="2. File Temp sistem &amp; user" FontSize="11" Foreground="#52525B"/>
                                    </StackPanel>
                                    <StackPanel Orientation="Horizontal" Margin="0,3,10,3">
                                        <Ellipse x:Name="StepDot3" Width="8" Height="8" Fill="#D4D4D8" Margin="0,0,8,0" VerticalAlignment="Center"/>
                                        <TextBlock x:Name="StepLbl3" Text="3. Cache Windows Update &amp; DO" FontSize="11" Foreground="#52525B"/>
                                    </StackPanel>
                                    <StackPanel Orientation="Horizontal" Margin="0,3,0,3">
                                        <Ellipse x:Name="StepDot4" Width="8" Height="8" Fill="#D4D4D8" Margin="0,0,8,0" VerticalAlignment="Center"/>
                                        <TextBlock x:Name="StepLbl4" Text="4. Crash Dumps, WER, Logs &amp; UWP" FontSize="11" Foreground="#52525B"/>
                                    </StackPanel>
                                    <StackPanel Orientation="Horizontal" Margin="0,3,10,3">
                                        <Ellipse x:Name="StepDot5" Width="8" Height="8" Fill="#D4D4D8" Margin="0,0,8,0" VerticalAlignment="Center"/>
                                        <TextBlock x:Name="StepLbl5" Text="5. Recycle Bin &amp; Flush DNS" FontSize="11" Foreground="#52525B"/>
                                    </StackPanel>
                                    <StackPanel Orientation="Horizontal" Margin="0,3,0,3">
                                        <Ellipse x:Name="StepDot6" Width="8" Height="8" Fill="#D4D4D8" Margin="0,0,8,0" VerticalAlignment="Center"/>
                                        <TextBlock x:Name="StepLbl6" Text="6. Windows Disk Cleanup" FontSize="11" Foreground="#52525B"/>
                                    </StackPanel>
                                    <StackPanel Orientation="Horizontal" Margin="0,3,10,3">
                                        <Ellipse x:Name="StepDot7" Width="8" Height="8" Fill="#D4D4D8" Margin="0,0,8,0" VerticalAlignment="Center"/>
                                        <TextBlock x:Name="StepLbl7" Text="7. Component Store (DISM WinSxS)" FontSize="11" Foreground="#52525B"/>
                                    </StackPanel>
                                </UniformGrid>
                            </Border>
                            <StackPanel Grid.Row="3" Margin="0,0,0,14">
                                <DockPanel Margin="0,0,0,5">
                                    <TextBlock x:Name="CleanStepText" Text="Siap menjalankan 7 tahap pembersihan." FontSize="11" FontWeight="SemiBold" Foreground="#52525B"/>
                                    <TextBlock x:Name="CleanPctText" Text="0%" FontSize="11" FontWeight="Bold" Foreground="#111111" DockPanel.Dock="Right" HorizontalAlignment="Right"/>
                                </DockPanel>
                                <Border Background="#ECECF0" CornerRadius="4" Height="7" ClipToBounds="True">
                                    <ProgressBar x:Name="CleanProgressBar" Minimum="0" Maximum="100" Value="0"
                                                 Background="Transparent" Foreground="#111111" BorderThickness="0" Height="7"/>
                                </Border>
                            </StackPanel>
                            <DockPanel Grid.Row="4" VerticalAlignment="Center">
                                <Button x:Name="BtnStartClean" Content="Start Deep Clean" Style="{StaticResource PrimaryPillBtn}" Padding="20,8" FontSize="12" DockPanel.Dock="Left"/>
                                <TextBlock Text="Service update yang sedang aktif akan otomatis dinyalakan kembali." FontSize="11" Foreground="#A1A1AA" VerticalAlignment="Center" Margin="14,0,0,0"/>
                            </DockPanel>
                        </Grid>
                    </Border>
                </StackPanel>
            </ScrollViewer>

            <!-- ============================================================ -->
            <!-- VIEW 3: REPAIR                                               -->
            <!-- ============================================================ -->
            <ScrollViewer x:Name="RepairView" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
                <UniformGrid Columns="2" VerticalAlignment="Top">
                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}" Stroke="#059669"
                                      Data="M12,3 A9,9 0 1,1 5.6,5.6 M5,3 V7 H9 M12,7 V12 L15,14"/>
                                <Border x:Name="RpPill" Style="{StaticResource StatusPill}" Background="#ECFDF5" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="RpBadge" Text="Recommended" FontSize="10.5" FontWeight="SemiBold" Foreground="#059669"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="System Restore Point" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Buat titik pemulihan Windows sebelum menghapus AI atau mengubah policy sistem." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnCreateRP" Content="Create Point" Style="{StaticResource PrimaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}" Stroke="#2563EB"
                                      Data="M3,12 H7 L10,5 L14,19 L17,12 H21"/>
                                <Border x:Name="HealthPill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="HealthBadge" Text="Idle" FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="System Health (DISM + SFC)" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Scan &amp; perbaiki file sistem Windows yang rusak dengan DISM /RestoreHealth &amp; SFC /scannow." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnSysHealth" Content="Run Repair" Style="{StaticResource PrimaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}"
                                      Data="M12,2 A10,10 0 1,0 12,22 A10,10 0 1,0 12,2 M2,12 H22 M12,2 C15,5.5 15,18.5 12,22 M12,2 C9,5.5 9,18.5 12,22"/>
                                <Border x:Name="NetPill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="NetBadge" Text="Ready" FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="Network Stack Reset" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Flush DNS, reset Winsock &amp; TCP/IP stack untuk memperbaiki koneksi internet bermasalah." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnNetReset" Content="Reset Network" Style="{StaticResource PrimaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}"
                                      Data="M6,7 L5,20 H19 L18,7 Z M9,7 V5 A3,3 0 0,1 15,5 V7"/>
                                <Border x:Name="StorePill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="StoreBadge" Text="Ready" FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="Microsoft Store Repair" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Perbaiki Store macet/muter: buka blokir policy, pulihkan service &amp; DO cache, WSReset &amp; re-register." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnStoreRepair" Content="Repair Store" Style="{StaticResource PrimaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}"
                                      Data="M4,4 H10 V10 H4 Z M14,4 H20 V10 H14 Z M4,14 H10 V20 H4 Z M14,14 H20 V20 H14 Z"/>
                                <Border x:Name="IconPill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="IconBadge" Text="Ready" FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="Icon &amp; Thumbnail Cache" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Bangun ulang cache ikon &amp; thumbnail Explorer jika ikon desktop tampil putih atau rusak." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnIconCache" Content="Rebuild Cache" Style="{StaticResource PrimaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}"
                                      Data="M4,12 A8,8 0 0,1 18,6.5 L20,4 V9 H15 M20,12 A8,8 0 0,1 6,17.5 L4,20 V15 H9"/>
                                <Border x:Name="WuFixPill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="WuFixBadge" Text="Ready" FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="Windows Update Repair" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Bersihkan folder SoftwareDistribution &amp; catroot2 lalu restart service inti Windows Update." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnWuRepair" Content="Fix Update" Style="{StaticResource PrimaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>
                </UniformGrid>
            </ScrollViewer>

            <!-- ============================================================ -->
            <!-- VIEW 4: SECURITY (OPTIMIZE WINDOWS SECURITY - CPU/RAM LIGHT) -->
            <!-- ============================================================ -->
            <ScrollViewer x:Name="SecurityView" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
                <UniformGrid Columns="2" VerticalAlignment="Top">
                    <!-- CARD 1: CPU & SCAN THROTTLING -->
                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}" Stroke="#059669"
                                      Data="M4,15 A8,8 0 1,1 20,15 M12,15 L16,10 M12,15 A1.5,1.5 0 1,0 12,15.1"/>
                                <Border x:Name="SecCpuPill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="SecCpuBadge" Text="..." FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="CPU &amp; Scan Throttling" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Batasi CPU Defender ke 1% (min. mesin 5%, default 50%), aktifkan Low CPU Priority untuk semua scan." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnSecCpuApply" Content="Limit 1%" Style="{StaticResource PrimaryPillBtn}" Margin="0,0,7,0"/>
                                <Button x:Name="BtnSecCpuReset" Content="Default" Style="{StaticResource SecondaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <!-- CARD 2: IDLE-ONLY SCHEDULE & ANTI-BOOT SPIKE -->
                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}" Stroke="#2563EB"
                                      Data="M12,3 A9,9 0 1,0 12,21 A9,9 0 1,0 12,3 M12,7 V12 L15.5,14"/>
                                <Border x:Name="SecIdlePill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="SecIdleBadge" Text="..." FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="Idle-Only &amp; Anti Boot Spike" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Matikan Catch-up Scan (biang CPU 100% saat boot) &amp; kunci 4 task Defender agar hanya jalan saat Idle." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnSecIdleApply" Content="Set Idle Only" Style="{StaticResource PrimaryPillBtn}" Margin="0,0,7,0"/>
                                <Button x:Name="BtnSecIdleReset" Content="Default" Style="{StaticResource SecondaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <!-- CARD 3: LIGHT SCAN SCOPE (HEMAT RAM) -->
                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}" Stroke="#7C3AED"
                                      Data="M4,6 H20 V18 H4 Z M8,10 H16 M8,14 H13"/>
                                <Border x:Name="SecRamPill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="SecRamBadge" Text="..." FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="Light Scan Scope (Hemat RAM)" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Stop ekstraksi arsip .zip/.iso, email &amp; USB di background (RAM jauh turun; Real-Time tetap scan file dibuka)." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnSecRamApply" Content="Save RAM" Style="{StaticResource PrimaryPillBtn}" Margin="0,0,7,0"/>
                                <Button x:Name="BtnSecRamReset" Content="Default" Style="{StaticResource SecondaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <!-- CARD 4: CLOUD TELEMETRY & CACHE TRIMMER -->
                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}" Stroke="#D97706"
                                      Data="M6,18 H18 A4,4 0 0,0 18.5,10.2 A5.5,5.5 0 0,0 8,9 A4.5,4.5 0 0,0 6,18 Z M4,4 L20,20"/>
                                <Border x:Name="SecTelPill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="SecTelBadge" Text="..." FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="Telemetry &amp; Cache Trimmer" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Hentikan upload sampel otomatis &amp; bersihkan cache/history Defender yang bikin RAM MsMpEng bengkak." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnSecTelApply" Content="Optimize" Style="{StaticResource PrimaryPillBtn}" Margin="0,0,6,0"/>
                                <Button x:Name="BtnSecTrimCache" Content="Trim Cache" Style="{StaticResource SecondaryPillBtn}" Margin="0,0,6,0"/>
                                <Button x:Name="BtnSecTelReset" Content="Default" Style="{StaticResource SecondaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <!-- CARD 5: CORE ISOLATION (VBS & HVCI) -->
                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}" Stroke="#DC2626"
                                      Data="M12,2 L4,5.5 V11 C4,16.2 7.4,20.2 12,22 C16.6,20.2 20,16.2 20,11 V5.5 Z M9,9 L15,15 M15,9 L9,15"/>
                                <Border x:Name="SecVbsPill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="SecVbsBadge" Text="..." FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="Core Isolation (VBS &amp; HVCI)" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Opsional (Winhance): matikan Memory Integrity/VBS untuk hemat 5-15% CPU &amp; RAM (Defender tetap aktif)." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnSecVbsOff" Content="Disable VBS" Style="{StaticResource PrimaryPillBtn}" Margin="0,0,7,0"/>
                                <Button x:Name="BtnSecVbsOn"  Content="Restore" Style="{StaticResource SecondaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>

                    <!-- CARD 6: SMART FOLDER EXCLUSIONS -->
                    <Border Style="{StaticResource BentoCard}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0">
                                <Path Style="{StaticResource IconPath}" Stroke="#111111"
                                      Data="M3,7 H9 L11,9 H21 V19 H3 Z M12,12 V16 M10,14 H14"/>
                                <Border x:Name="SecExclPill" Style="{StaticResource StatusPill}" DockPanel.Dock="Right" HorizontalAlignment="Right">
                                    <TextBlock x:Name="SecExclBadge" Text="..." FontSize="10.5" FontWeight="SemiBold" Foreground="#71717A"/>
                                </Border>
                            </DockPanel>
                            <StackPanel Grid.Row="1" Margin="0,7,0,10">
                                <TextBlock Text="Smart Folder Exclusions" FontSize="14" FontWeight="Bold" Foreground="#111111"/>
                                <TextBlock Text="Kecualikan folder game/coding berat agar Defender tidak scan berulang (root drive &amp; Downloads dijaga aman)." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <StackPanel Grid.Row="2" Orientation="Horizontal">
                                <Button x:Name="BtnSecExclAdd"  Content="Add Folder" Style="{StaticResource PrimaryPillBtn}" Margin="0,0,6,0"/>
                                <Button x:Name="BtnSecExclList" Content="List" Style="{StaticResource SecondaryPillBtn}" Margin="0,0,6,0"/>
                                <Button x:Name="BtnSecExclRem"  Content="Remove" Style="{StaticResource SecondaryPillBtn}"/>
                            </StackPanel>
                        </Grid>
                    </Border>
                </UniformGrid>
            </ScrollViewer>

            <!-- ============================================================ -->
            <!-- VIEW 5: REMOVE AI (OVERVIEW 2x3 + CLICK-TO-INSPECT DETAIL)   -->
            <!-- ============================================================ -->
            <Grid x:Name="RemoveAiView" Visibility="Collapsed">
                <ScrollViewer x:Name="AiGridView" VerticalScrollBarVisibility="Auto" Visibility="Visible">
                    <UniformGrid x:Name="AiCatGrid" Columns="2" VerticalAlignment="Top"/>
                </ScrollViewer>

                <Grid x:Name="AiDetailView" Visibility="Collapsed">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>

                    <Border Grid.Row="0" Style="{StaticResource BentoCard}" Padding="14,10">
                        <DockPanel>
                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center" DockPanel.Dock="Left">
                                <Button x:Name="BtnAiBack" Content="&lt; Back" Style="{StaticResource SecondaryPillBtn}" Padding="10,5" Margin="0,0,10,0"/>
                                <StackPanel VerticalAlignment="Center">
                                    <StackPanel Orientation="Horizontal">
                                        <TextBlock x:Name="DetailCatTitle" Text="Category" FontSize="14.5" FontWeight="Bold" Foreground="#111111" VerticalAlignment="Center"/>
                                        <Border x:Name="DetailCatPill" Style="{StaticResource StatusPill}" Margin="8,0,0,0">
                                            <TextBlock x:Name="DetailCatBadge" Text="0/0 Clean" FontSize="10" FontWeight="SemiBold" Foreground="#71717A"/>
                                        </Border>
                                    </StackPanel>
                                    <TextBlock Text="Centang item untuk melihat &amp; memilih komponen AI / Copilot yang akan dihapus." FontSize="10.5" Foreground="#71717A"/>
                                </StackPanel>
                            </StackPanel>

                            <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" HorizontalAlignment="Right" VerticalAlignment="Center">
                                <Button x:Name="BtnDetailSelAll"  Content="All"             Style="{StaticResource GhostBtn}" Margin="0,0,2,0"/>
                                <Button x:Name="BtnDetailSelNone" Content="None"            Style="{StaticResource GhostBtn}" Margin="0,0,8,0"/>
                                <Button x:Name="BtnDetailApply"   Content="Remove Selected" Style="{StaticResource PrimaryPillBtn}" Background="#DC2626" Margin="0,0,6,0"/>
                                <Button x:Name="BtnDetailRestore" Content="Restore"         Style="{StaticResource SecondaryPillBtn}"/>
                            </StackPanel>
                        </DockPanel>
                    </Border>

                    <Border Grid.Row="1" Style="{StaticResource BentoCard}" Padding="12,10">
                        <ScrollViewer VerticalScrollBarVisibility="Auto">
                            <StackPanel x:Name="DetailItemsPanel"/>
                        </ScrollViewer>
                    </Border>
                </Grid>
            </Grid>
        </Grid>

        <!-- ACTIVITY LOG BAR -->
        <Border Grid.Row="3" Background="#FFFFFF" BorderBrush="{StaticResource CardBorderBrush}" BorderThickness="1,1,1,2" CornerRadius="16" Padding="14,8" Margin="5,0,5,0">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>
                <DockPanel Grid.Row="0" Margin="0,0,0,4">
                    <TextBlock Text="ACTIVITY LOG (AUTO-SAVED)" FontSize="10" FontWeight="Bold" Foreground="#A1A1AA" VerticalAlignment="Center"/>
                    <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" HorizontalAlignment="Right">
                        <Button x:Name="OpenLogBtn"    Content="Open Last Log" Style="{StaticResource GhostBtn}" Margin="0,0,4,0"/>
                        <Button x:Name="OpenLogDirBtn" Content="Logs Folder"   Style="{StaticResource GhostBtn}" Margin="0,0,4,0"/>
                        <Button x:Name="ClearLogBtn"   Content="Clear"         Style="{StaticResource GhostBtn}"/>
                    </StackPanel>
                </DockPanel>
                <TextBox Grid.Row="1" x:Name="LogBox" IsReadOnly="True" VerticalScrollBarVisibility="Auto"
                         Background="Transparent" Foreground="#3F3F46" BorderThickness="0"
                         FontFamily="Consolas" FontSize="11" TextWrapping="Wrap"/>
            </Grid>
        </Border>
    </Grid>
</Window>
'@

try {
    $reader = New-Object System.Xml.XmlNodeReader $xaml
    $window = [Windows.Markup.XamlReader]::Load($reader)
} catch {
    [System.Windows.MessageBox]::Show("Gagal memuat antarmuka XAML:`n$($_.Exception.Message)", "Windows Control Error", 'OK', 'Error') | Out-Null
    exit 1
}

# ============================================================================
# BINDING KONTROL UI
# ============================================================================
$osInfoText       = $window.FindName('OsInfoText')
$greetingText     = $window.FindName('GreetingText')
$heroTitleText    = $window.FindName('HeroTitleText')
$secHeroActions   = $window.FindName('SecHeroActions')
$btnSecOptAll     = $window.FindName('BtnSecOptAll')
$btnSecDefAll     = $window.FindName('BtnSecDefAll')
$aiHeroActions    = $window.FindName('AiHeroActions')
$btnNukeAllAi     = $window.FindName('BtnNukeAllAi')
$btnRestoreAllAi  = $window.FindName('BtnRestoreAllAi')
$refreshBtn       = $window.FindName('RefreshBtn')
$openLogBtn       = $window.FindName('OpenLogBtn')
$openLogDirBtn    = $window.FindName('OpenLogDirBtn')
$clearLogBtn      = $window.FindName('ClearLogBtn')
$logBox           = $window.FindName('LogBox')

$tabUpdatesBtn    = $window.FindName('TabUpdatesBtn')
$tabCleaningBtn   = $window.FindName('TabCleaningBtn')
$tabRepairBtn     = $window.FindName('TabRepairBtn')
$tabSecurityBtn   = $window.FindName('TabSecurityBtn')
$tabRemoveAiBtn   = $window.FindName('TabRemoveAiBtn')

$updatesView      = $window.FindName('UpdatesView')
$cleaningView     = $window.FindName('CleaningView')
$repairView       = $window.FindName('RepairView')
$securityView     = $window.FindName('SecurityView')
$removeAiView     = $window.FindName('RemoveAiView')

# Updates
$secPill          = $window.FindName('SecPill');       $secBadge         = $window.FindName('SecBadge')
$pausePill        = $window.FindName('PausePill');     $pauseBadge       = $window.FindName('PauseBadge')
$blockPill        = $window.FindName('BlockPill');     $blockBadge       = $window.FindName('BlockBadge')
$driverPill       = $window.FindName('DriverPill');    $driverBadge      = $window.FindName('DriverBadge')
$targetPill       = $window.FindName('TargetPill');    $targetBadge      = $window.FindName('TargetBadge')
$orgPill          = $window.FindName('OrgPill');       $orgBadge         = $window.FindName('OrgBadge')
$targetVerBox     = $window.FindName('TargetVerBox');  $chkDeepPolicy    = $window.FindName('ChkDeepPolicy')
$btnSecApply      = $window.FindName('BtnSecApply');   $btnSecReset      = $window.FindName('BtnSecReset')
$btnPause         = $window.FindName('BtnPause');      $btnManualUpd     = $window.FindName('BtnManualUpd'); $btnUnpause = $window.FindName('BtnUnpause')
$btnHardBlock     = $window.FindName('BtnHardBlock');  $btnHardUnblock   = $window.FindName('BtnHardUnblock')
$btnDisableDriver = $window.FindName('BtnDisableDriver'); $btnEnableDriver = $window.FindName('BtnEnableDriver')
$btnTargetLock    = $window.FindName('BtnTargetLock'); $btnTargetReset   = $window.FindName('BtnTargetReset')
$btnFactoryReset  = $window.FindName('BtnFactoryReset')

# Cleaning
$statSysLabel     = $window.FindName('StatSysLabel');  $statSysFree      = $window.FindName('StatSysFree');  $statSysSub = $window.FindName('StatSysSub')
$statAllFree      = $window.FindName('StatAllFree');   $statAllSub       = $window.FindName('StatAllSub')
$statFreedVal     = $window.FindName('StatFreedVal');  $statFreedSub     = $window.FindName('StatFreedSub')
$cleanPill        = $window.FindName('CleanPill');     $cleanBadge       = $window.FindName('CleanBadge')
$cleanStepText    = $window.FindName('CleanStepText'); $cleanPctText     = $window.FindName('CleanPctText'); $cleanProgressBar = $window.FindName('CleanProgressBar')
$btnStartClean    = $window.FindName('BtnStartClean')
$stepDots = @(); $stepLbls = @()
for ($i = 1; $i -le 7; $i++) { $stepDots += $window.FindName("StepDot$i"); $stepLbls += $window.FindName("StepLbl$i") }

# Repair
$rpPill           = $window.FindName('RpPill');        $rpBadge          = $window.FindName('RpBadge')
$healthPill       = $window.FindName('HealthPill');    $healthBadge      = $window.FindName('HealthBadge')
$netPill          = $window.FindName('NetPill');       $netBadge         = $window.FindName('NetBadge')
$storePill        = $window.FindName('StorePill');     $storeBadge       = $window.FindName('StoreBadge')
$iconPill         = $window.FindName('IconPill');      $iconBadge        = $window.FindName('IconBadge')
$wuFixPill        = $window.FindName('WuFixPill');     $wuFixBadge       = $window.FindName('WuFixBadge')
$btnCreateRP      = $window.FindName('BtnCreateRP');   $btnSysHealth     = $window.FindName('BtnSysHealth')
$btnNetReset      = $window.FindName('BtnNetReset');   $btnStoreRepair   = $window.FindName('BtnStoreRepair')
$btnIconCache     = $window.FindName('BtnIconCache');  $btnWuRepair      = $window.FindName('BtnWuRepair')

# Security (Optimize Windows Security)
$secCpuPill       = $window.FindName('SecCpuPill');    $secCpuBadge      = $window.FindName('SecCpuBadge')
$secIdlePill      = $window.FindName('SecIdlePill');   $secIdleBadge     = $window.FindName('SecIdleBadge')
$secRamPill       = $window.FindName('SecRamPill');    $secRamBadge      = $window.FindName('SecRamBadge')
$secTelPill       = $window.FindName('SecTelPill');    $secTelBadge      = $window.FindName('SecTelBadge')
$secVbsPill       = $window.FindName('SecVbsPill');    $secVbsBadge      = $window.FindName('SecVbsBadge')
$secExclPill      = $window.FindName('SecExclPill');   $secExclBadge     = $window.FindName('SecExclBadge')
$btnSecCpuApply   = $window.FindName('BtnSecCpuApply'); $btnSecCpuReset  = $window.FindName('BtnSecCpuReset')
$btnSecIdleApply  = $window.FindName('BtnSecIdleApply'); $btnSecIdleReset = $window.FindName('BtnSecIdleReset')
$btnSecRamApply   = $window.FindName('BtnSecRamApply'); $btnSecRamReset  = $window.FindName('BtnSecRamReset')
$btnSecTelApply   = $window.FindName('BtnSecTelApply'); $btnSecTrimCache = $window.FindName('BtnSecTrimCache'); $btnSecTelReset = $window.FindName('BtnSecTelReset')
$btnSecVbsOff     = $window.FindName('BtnSecVbsOff');  $btnSecVbsOn      = $window.FindName('BtnSecVbsOn')
$btnSecExclAdd    = $window.FindName('BtnSecExclAdd'); $btnSecExclList   = $window.FindName('BtnSecExclList');  $btnSecExclRem  = $window.FindName('BtnSecExclRem')

# Remove AI
$aiGridView       = $window.FindName('AiGridView')
$aiCatGrid        = $window.FindName('AiCatGrid')
$aiDetailView     = $window.FindName('AiDetailView')
$btnAiBack        = $window.FindName('BtnAiBack')
$detailCatTitle   = $window.FindName('DetailCatTitle')
$detailCatPill    = $window.FindName('DetailCatPill')
$detailCatBadge   = $window.FindName('DetailCatBadge')
$btnDetailSelAll  = $window.FindName('BtnDetailSelAll')
$btnDetailSelNone = $window.FindName('BtnDetailSelNone')
$btnDetailApply   = $window.FindName('BtnDetailApply')
$btnDetailRestore = $window.FindName('BtnDetailRestore')
$detailItemsPanel = $window.FindName('DetailItemsPanel')

$greetingText.Text = "Hi $($env:USERNAME),"
$osInfoText.Text   = "$($script:OsProduct.Replace('Windows ', 'Win ')) $($script:OsVer) | $($script:OsEdition)"
$targetVerBox.Text = $script:OsVer

# ============================================================================
# BANGUN 6 KARTU KATEGORI REMOVE AI (KLIK -> DETAIL INSPECTOR)
# ============================================================================
$script:AiCatCardsUI     = @{}
$script:DetailCheckboxes = @()
$script:AiDynamicBtns    = New-Object System.Collections.Generic.List[object]

function Open-AiCategoryDetail([string]$CatId) {
    $cat = $script:AiCategories | Where-Object { $_.Id -eq $CatId } | Select-Object -First 1
    if (-not $cat) { return }
    $script:ActiveCatId = $CatId
    $detailCatTitle.Text = $cat.Title
    $detailItemsPanel.Children.Clear()
    $script:DetailCheckboxes = @()

    $cleanCnt = 0
    foreach ($item in $cat.Items) {
        $isClean = Test-AiItemClean $item
        if ($isClean) { $cleanCnt++ }

        $rowCard = New-Object System.Windows.Controls.Border
        $rowCard.Background = $script:BrushConv.ConvertFromString('#F8F8FA')
        $rowCard.BorderBrush = $script:BrushConv.ConvertFromString('#ECECF0')
        $rowCard.BorderThickness = New-Object System.Windows.Thickness(1)
        $rowCard.CornerRadius = New-Object System.Windows.CornerRadius(12)
        $rowCard.Padding = New-Object System.Windows.Thickness(12,8,12,8)
        $rowCard.Margin = New-Object System.Windows.Thickness(0,0,0,6)

        $sp = New-Object System.Windows.Controls.StackPanel
        $topRow = New-Object System.Windows.Controls.DockPanel

        $pill = New-Object System.Windows.Controls.Border
        $pill.CornerRadius = New-Object System.Windows.CornerRadius(9)
        $pill.Padding = New-Object System.Windows.Thickness(7,2,7,2)
        $pill.VerticalAlignment = 'Center'
        [System.Windows.Controls.DockPanel]::SetDock($pill, [System.Windows.Controls.Dock]::Right)
        $pLbl = New-Object System.Windows.Controls.TextBlock
        $pLbl.FontSize = 10; $pLbl.FontWeight = 'SemiBold'
        $pill.Child = $pLbl
        if ($isClean) { Set-PillBadge $pill $pLbl "Removed / Off" '#ECFDF5' '#059669' }
        else          { Set-PillBadge $pill $pLbl "Active / Present" '#FEF2F2' '#DC2626' }

        $chk = New-Object System.Windows.Controls.CheckBox
        $chk.Content = $item.Name
        $chk.IsChecked = $true
        $chk.FontSize = 12
        $chk.FontWeight = 'Bold'
        $chk.Foreground = $script:BrushConv.ConvertFromString('#111111')
        $chk.VerticalAlignment = 'Center'
        $chk.VerticalContentAlignment = 'Center'
        $chk.Cursor = [System.Windows.Input.Cursors]::Hand

        [void]$topRow.Children.Add($pill)
        [void]$topRow.Children.Add($chk)
        [void]$sp.Children.Add($topRow)

        $descTb = New-Object System.Windows.Controls.TextBlock
        $descTb.Text = $item.Desc
        $descTb.FontSize = 11
        $descTb.Foreground = $script:BrushConv.ConvertFromString('#52525B')
        $descTb.Margin = New-Object System.Windows.Thickness(22,2,0,4)
        $descTb.TextWrapping = 'Wrap'
        [void]$sp.Children.Add($descTb)

        $prevBox = New-Object System.Windows.Controls.Border
        $prevBox.Background = $script:BrushConv.ConvertFromString('#FFFFFF')
        $prevBox.BorderBrush = $script:BrushConv.ConvertFromString('#E4E4E7')
        $prevBox.BorderThickness = New-Object System.Windows.Thickness(1)
        $prevBox.CornerRadius = New-Object System.Windows.CornerRadius(7)
        $prevBox.Padding = New-Object System.Windows.Thickness(8,3,8,3)
        $prevBox.Margin = New-Object System.Windows.Thickness(22,0,0,0)

        $prevTb = New-Object System.Windows.Controls.TextBlock
        $prevTb.Text = $item.Preview
        $prevTb.FontFamily = New-Object System.Windows.Media.FontFamily('Consolas')
        $prevTb.FontSize = 10.2
        $prevTb.Foreground = $script:BrushConv.ConvertFromString('#3F3F46')
        $prevTb.TextWrapping = 'Wrap'
        $prevBox.Child = $prevTb
        [void]$sp.Children.Add($prevBox)

        $rowCard.Child = $sp
        [void]$detailItemsPanel.Children.Add($rowCard)
        $script:DetailCheckboxes += @{ CheckBox=$chk; Item=$item; Pill=$pill; Label=$pLbl }
    }

    $tot = $cat.Items.Count
    if ($cleanCnt -eq $tot) { Set-PillBadge $detailCatPill $detailCatBadge "$cleanCnt/$tot Clean" '#ECFDF5' '#059669' }
    elseif ($cleanCnt -gt 0) { Set-PillBadge $detailCatPill $detailCatBadge "$cleanCnt/$tot Partial" '#FFFBEB' '#D97706' }
    else { Set-PillBadge $detailCatPill $detailCatBadge "0/$tot Clean" '#FEF2F2' '#DC2626' }

    $aiGridView.Visibility   = 'Collapsed'
    $aiDetailView.Visibility = 'Visible'
}

foreach ($cat in $script:AiCategories) {
    $card = New-Object System.Windows.Controls.Border
    $card.Style = $window.Resources['InteractiveCard']
    $card.Tag   = $cat.Id

    $g = New-Object System.Windows.Controls.Grid
    $r0 = New-Object System.Windows.Controls.RowDefinition; $r0.Height = [System.Windows.GridLength]::Auto
    $r1 = New-Object System.Windows.Controls.RowDefinition; $r1.Height = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
    $r2 = New-Object System.Windows.Controls.RowDefinition; $r2.Height = [System.Windows.GridLength]::Auto
    [void]$g.RowDefinitions.Add($r0); [void]$g.RowDefinitions.Add($r1); [void]$g.RowDefinitions.Add($r2)

    $topDp = New-Object System.Windows.Controls.DockPanel
    [System.Windows.Controls.Grid]::SetRow($topDp, 0)

    $icon = New-Object System.Windows.Shapes.Path
    $icon.Style  = $window.Resources['IconPath']
    $icon.Stroke = $script:BrushConv.ConvertFromString($cat.Stroke)
    $icon.Data   = [System.Windows.Media.Geometry]::Parse($cat.Icon)

    $pill = New-Object System.Windows.Controls.Border
    $pill.Style = $window.Resources['StatusPill']
    $pill.HorizontalAlignment = 'Right'
    [System.Windows.Controls.DockPanel]::SetDock($pill, [System.Windows.Controls.Dock]::Right)
    $pLbl = New-Object System.Windows.Controls.TextBlock
    $pLbl.Text = '...'; $pLbl.FontSize = 10.5; $pLbl.FontWeight = 'SemiBold'
    $pill.Child = $pLbl

    [void]$topDp.Children.Add($pill)
    [void]$topDp.Children.Add($icon)
    [void]$g.Children.Add($topDp)

    $midSp = New-Object System.Windows.Controls.StackPanel
    $midSp.Margin = New-Object System.Windows.Thickness(0,7,0,10)
    $midSp.Background = [System.Windows.Media.Brushes]::Transparent
    $midSp.Tag = $cat.Id
    [System.Windows.Controls.Grid]::SetRow($midSp, 1)

    $titleDp = New-Object System.Windows.Controls.DockPanel
    $chevron = New-Object System.Windows.Controls.TextBlock
    $chevron.Text = "Lihat $($cat.Items.Count) item >"
    $chevron.FontSize = 10.5; $chevron.FontWeight = 'SemiBold'
    $chevron.Foreground = $script:BrushConv.ConvertFromString('#2563EB')
    $chevron.VerticalAlignment = 'Center'
    [System.Windows.Controls.DockPanel]::SetDock($chevron, [System.Windows.Controls.Dock]::Right)

    $titleTb = New-Object System.Windows.Controls.TextBlock
    $titleTb.Text = $cat.Title; $titleTb.FontSize = 14; $titleTb.FontWeight = 'Bold'
    $titleTb.Foreground = $script:BrushConv.ConvertFromString('#111111')

    [void]$titleDp.Children.Add($chevron)
    [void]$titleDp.Children.Add($titleTb)
    [void]$midSp.Children.Add($titleDp)

    $descTb = New-Object System.Windows.Controls.TextBlock
    $descTb.Text = $cat.Desc; $descTb.FontSize = 11; $descTb.Foreground = $script:BrushConv.ConvertFromString('#71717A')
    $descTb.Margin = New-Object System.Windows.Thickness(0,2,0,0); $descTb.TextWrapping = 'Wrap'
    [void]$midSp.Children.Add($descTb)
    [void]$g.Children.Add($midSp)

    $midSp.Add_MouseLeftButtonUp({ param($s,$e); $e.Handled = $true; Open-AiCategoryDetail $s.Tag })
    $topDp.Add_MouseLeftButtonUp({ param($s,$e); $e.Handled = $true; Open-AiCategoryDetail $s.Parent.Parent.Tag })

    $btnSp = New-Object System.Windows.Controls.StackPanel
    $btnSp.Orientation = 'Horizontal'
    [System.Windows.Controls.Grid]::SetRow($btnSp, 2)

    $btnOpen = New-Object System.Windows.Controls.Button
    $btnOpen.Content = 'Detail'; $btnOpen.Style = $window.Resources['PrimaryPillBtn']
    $btnOpen.Margin = New-Object System.Windows.Thickness(0,0,6,0); $btnOpen.Tag = $cat.Id
    $btnOpen.Add_Click({ param($s,$e); Open-AiCategoryDetail $s.Tag })

    $btnRem = New-Object System.Windows.Controls.Button
    $btnRem.Content = 'Remove All'; $btnRem.Style = $window.Resources['SecondaryPillBtn']
    $btnRem.Margin = New-Object System.Windows.Thickness(0,0,6,0); $btnRem.Tag = $cat.Id
    $btnRem.Add_Click({
        param($s,$e)
        $c = $script:AiCategories | Where-Object { $_.Id -eq $s.Tag } | Select-Object -First 1
        if (-not $c) { return }
        Set-AllButtonsEnabled $false
        try {
            Write-UiLog "=== REMOVE AI: $($c.Title) ($($c.Items.Count) item) ==="
            $needExp = $false
            foreach ($it in $c.Items) {
                Invoke-ApplyAiItem $it
                if ($it.RestartExp) { $needExp = $true }
            }
            if ($needExp) { Restart-ExplorerSafe; Write-UiLog "Explorer dimulai ulang agar perubahan AI langsung berlaku." }
            Broadcast-SettingChange
            Write-UiLog "BERHASIL: Semua komponen AI kategori '$($c.Title)' dibersihkan."
        } catch { Write-UiLog "ERROR Remove AI $($c.Title): $($_.Exception.Message)" }
        finally { Refresh-AllStatus; Set-AllButtonsEnabled $true }
    })

    $btnDef = New-Object System.Windows.Controls.Button
    $btnDef.Content = 'Restore'; $btnDef.Style = $window.Resources['SecondaryPillBtn']; $btnDef.Tag = $cat.Id
    $btnDef.Add_Click({
        param($s,$e)
        $c = $script:AiCategories | Where-Object { $_.Id -eq $s.Tag } | Select-Object -First 1
        if (-not $c) { return }
        Set-AllButtonsEnabled $false
        try {
            Write-UiLog "=== RESTORE AI POLICIES: $($c.Title) ==="
            $needExp = $false
            foreach ($it in $c.Items) {
                Invoke-RestoreAiItem $it
                if ($it.RestartExp) { $needExp = $true }
            }
            if ($needExp) { Restart-ExplorerSafe }
            Broadcast-SettingChange
            Write-UiLog "BERHASIL: Policy kategori '$($c.Title)' dikembalikan ke default."
        } catch { Write-UiLog "ERROR Restore $($c.Title): $($_.Exception.Message)" }
        finally { Refresh-AllStatus; Set-AllButtonsEnabled $true }
    })

    [void]$script:AiDynamicBtns.Add($btnOpen)
    [void]$script:AiDynamicBtns.Add($btnRem)
    [void]$script:AiDynamicBtns.Add($btnDef)

    [void]$btnSp.Children.Add($btnOpen)
    [void]$btnSp.Children.Add($btnRem)
    [void]$btnSp.Children.Add($btnDef)
    [void]$g.Children.Add($btnSp)

    $card.Child = $g
    [void]$aiCatGrid.Children.Add($card)
    $script:AiCatCardsUI[$cat.Id] = @{ Pill=$pill; Label=$pLbl; Cat=$cat }
}

# ============================================================================
# MASKED INPUT TARGET RELEASE (2 ANGKA + H KAPITAL + 1 ANGKA)
# ============================================================================
function Test-TargetReleaseDraft([string]$Draft) {
    if ([string]::IsNullOrEmpty($Draft)) { return $true }
    switch ($Draft.Length) {
        1 { return ($Draft -match '^[0-9]$') }
        2 { return ($Draft -match '^[0-9]{2}$') }
        3 { return ($Draft -match '^[0-9]{2}H$') }
        4 { return ($Draft -match '^[0-9]{2}H[0-9]$') }
        default { return $false }
    }
}

$targetVerBox.Add_PreviewKeyDown({ param($s, $e); if ($e.Key -eq [System.Windows.Input.Key]::Space) { $e.Handled = $true } })
$targetVerBox.Add_PreviewTextInput({
    param($s, $e)
    $next = $s.Text.Substring(0, $s.SelectionStart) + $e.Text.ToUpper() + $s.Text.Substring($s.SelectionStart + $s.SelectionLength)
    if (-not (Test-TargetReleaseDraft $next)) { $e.Handled = $true }
})
[System.Windows.DataObject]::AddPastingHandler($targetVerBox, [System.Windows.DataObjectPastingEventHandler]{
    param($s, $e)
    if ($e.DataObject.GetDataPresent([string])) {
        $pasted = ([string]$e.DataObject.GetData([string])).Trim().ToUpper()
        $next = $s.Text.Substring(0, $s.SelectionStart) + $pasted + $s.Text.Substring($s.SelectionStart + $s.SelectionLength)
        if (-not (Test-TargetReleaseDraft $next)) { $e.CancelCommand() }
    } else { $e.CancelCommand() }
})

# ============================================================================
# HELPER UI, NAVIGASI & BACKGROUND RUNNER
# ============================================================================
function Write-UiLog([string]$Msg, [string]$Level = '') {
    $ts = Get-Date -Format 'HH:mm:ss'
    $logBox.AppendText("[$ts] $Msg`r`n")
    $logBox.ScrollToEnd()
    Write-FileLogLine -Msg $Msg -Level $Level
    [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Background)
}

function Set-AllButtonsEnabled([bool]$State) {
    $allBtns = @(
        $refreshBtn,$clearLogBtn,
        $tabUpdatesBtn,$tabCleaningBtn,$tabRepairBtn,$tabSecurityBtn,$tabRemoveAiBtn,
        $btnSecOptAll,$btnSecDefAll,$btnNukeAllAi,$btnRestoreAllAi,
        $btnSecApply,$btnSecReset,$btnPause,$btnManualUpd,$btnUnpause,
        $btnHardBlock,$btnHardUnblock,$btnDisableDriver,$btnEnableDriver,
        $btnTargetLock,$btnTargetReset,$btnFactoryReset,$chkDeepPolicy,
        $btnStartClean,
        $btnCreateRP,$btnSysHealth,$btnNetReset,$btnStoreRepair,$btnIconCache,$btnWuRepair,
        $btnSecCpuApply,$btnSecCpuReset,$btnSecIdleApply,$btnSecIdleReset,
        $btnSecRamApply,$btnSecRamReset,$btnSecTelApply,$btnSecTrimCache,$btnSecTelReset,
        $btnSecVbsOff,$btnSecVbsOn,$btnSecExclAdd,$btnSecExclList,$btnSecExclRem,
        $btnAiBack,$btnDetailSelAll,$btnDetailSelNone,$btnDetailApply,$btnDetailRestore
    )
    foreach ($b in $allBtns) { $b.IsEnabled = $State }
    foreach ($db in $script:AiDynamicBtns) { $db.IsEnabled = $State }
    [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Background)
}

function Switch-ActiveTab([string]$TabName) {
    $script:ActiveTab = $TabName
    $map = @{
        'Updates'  = @{ View=$updatesView;  Btn=$tabUpdatesBtn;  Title='Windows Update Control' }
        'Cleaning' = @{ View=$cleaningView; Btn=$tabCleaningBtn; Title='Windows Deep Cleaner' }
        'Repair'   = @{ View=$repairView;   Btn=$tabRepairBtn;   Title='System Repair Tools' }
        'Security' = @{ View=$securityView; Btn=$tabSecurityBtn; Title='Optimize Windows Security' }
        'RemoveAI' = @{ View=$removeAiView; Btn=$tabRemoveAiBtn; Title='Remove Windows AI & Copilot' }
    }
    foreach ($k in $map.Keys) {
        $entry = $map[$k]
        if ($k -eq $TabName) {
            $entry.View.Visibility = 'Visible'
            $entry.Btn.Background  = $script:BrushConv.ConvertFromString('#111111')
            $entry.Btn.Foreground  = $script:BrushConv.ConvertFromString('#FFFFFF')
            $heroTitleText.Text    = $entry.Title
        } else {
            $entry.View.Visibility = 'Collapsed'
            $entry.Btn.Background  = $script:BrushConv.ConvertFromString('Transparent')
            $entry.Btn.Foreground  = $script:BrushConv.ConvertFromString('#52525B')
        }
    }
    $secHeroActions.Visibility = if ($TabName -eq 'Security') { 'Visible' } else { 'Collapsed' }
    $aiHeroActions.Visibility  = if ($TabName -eq 'RemoveAI') { 'Visible' } else { 'Collapsed' }
    if ($TabName -eq 'Cleaning') { Refresh-DiskStatsUI }
    elseif ($TabName -eq 'Security') { Refresh-SecurityStatus }
    elseif ($TabName -eq 'RemoveAI') {
        $aiGridView.Visibility   = 'Visible'
        $aiDetailView.Visibility = 'Collapsed'
        $script:ActiveCatId      = $null
        Refresh-AiStatus
    }
}

function Set-StepVisual([int]$CurrentStep, [bool]$CompletedAll) {
    for ($i = 0; $i -lt 7; $i++) {
        $num = $i + 1
        if ($CompletedAll -or ($CurrentStep -gt $num)) { $stepDots[$i].Fill = $script:BrushConv.ConvertFromString('#10B981'); $stepLbls[$i].Foreground = $script:BrushConv.ConvertFromString('#111111') }
        elseif ($CurrentStep -eq $num) { $stepDots[$i].Fill = $script:BrushConv.ConvertFromString('#2563EB'); $stepLbls[$i].Foreground = $script:BrushConv.ConvertFromString('#111111') }
        else { $stepDots[$i].Fill = $script:BrushConv.ConvertFromString('#D4D4D8'); $stepLbls[$i].Foreground = $script:BrushConv.ConvertFromString('#71717A') }
    }
}

function Start-BackgroundJob([string]$JobTitle, [scriptblock]$WorkerScript, [hashtable]$InitialState, [scriptblock]$OnTick, [scriptblock]$OnComplete) {
    if ($script:BgBusy) { return }
    $script:BgBusy    = $true
    $script:BgJobName = $JobTitle
    Set-AllButtonsEnabled $false

    $stateHash = @{ Logs=[System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Done=$false; ErrorMsg=$null }
    if ($InitialState) { foreach ($k in $InitialState.Keys) { $stateHash[$k] = $InitialState[$k] } }
    $script:BgState = [hashtable]::Synchronized($stateHash)

    $script:BgPS = [powershell]::Create()
    [void]$script:BgPS.AddScript($WorkerScript).AddArgument($script:BgState)
    $script:BgAsync = $script:BgPS.BeginInvoke()

    $script:BgOnTick     = $OnTick
    $script:BgOnComplete = $OnComplete

    $script:BgTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:BgTimer.Interval = [TimeSpan]::FromMilliseconds(160)
    $script:BgTimer.Add_Tick({
        $msg = $null
        while ($script:BgState.Logs.TryDequeue([ref]$msg)) { Write-UiLog $msg }
        if ($script:BgOnTick) { & $script:BgOnTick $script:BgState }
        if (-not $script:BgState.Done) { return }

        $script:BgTimer.Stop()
        try { if ($script:BgPS -and $script:BgAsync) { [void]$script:BgPS.EndInvoke($script:BgAsync) } } catch {}
        if ($script:BgPS) { $script:BgPS.Dispose(); $script:BgPS = $null }

        $script:BgBusy = $false
        if ($script:BgOnComplete) { & $script:BgOnComplete $script:BgState }
        Set-AllButtonsEnabled $true
    })
    $script:BgTimer.Start()
}

# ============================================================================
# STATUS CHECKS REAL-TIME
# ============================================================================
function Refresh-DiskStatsUI {
    $ds = Get-DiskStats
    $statSysLabel.Text = "SYSTEM DRIVE ($($ds.SysDrive)) FREE"
    $statSysFree.Text  = Format-BytesHuman $ds.SysFree
    $statSysSub.Text   = "of $(Format-BytesHuman $ds.SysTotal) total"
    $statAllFree.Text  = Format-BytesHuman $ds.AllFree
    $statAllSub.Text   = "Across $($ds.DriveCount) fixed drive(s)"
}

function Test-IsHardBlocked {
    $wuStart   = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\wuauserv' -Name Start -ErrorAction SilentlyContinue).Start
    $waasStart = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\WaaSMedicSvc' -Name Start -ErrorAction SilentlyContinue).Start
    $ifeoOld   = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\UsoClient.exe' -Name Debugger -ErrorAction SilentlyContinue).Debugger
    $ifeoNew   = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\WaaSMedicAgent.exe' -Name Debugger -ErrorAction SilentlyContinue).Debugger
    $wsus      = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -Name UseWUServer -ErrorAction SilentlyContinue).UseWUServer
    return (($wuStart -eq 4) -or ($waasStart -eq 4) -or ($null -ne $ifeoOld) -or ($null -ne $ifeoNew) -or ($wsus -eq 1))
}

function Test-IsStoreBlockedByWu {
    $wuStart = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\wuauserv' -Name Start -ErrorAction SilentlyContinue).Start
    $doStart = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\DoSvc' -Name Start -ErrorAction SilentlyContinue).Start
    $wuPol   = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -ErrorAction SilentlyContinue
    $auPol   = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -ErrorAction SilentlyContinue
    if ($wuStart -eq 4 -or $doStart -eq 4) { return $true }
    if ($wuPol -and ($wuPol.DoNotConnectToWindowsUpdateInternetLocations -eq 1 -or $wuPol.DisableWindowsUpdateAccess -eq 1 -or $wuPol.DisableDualScan -eq 1)) { return $true }
    if ($auPol -and $auPol.UseWUServer -eq 1) {
        $storeRouted = ($auPol.UseUpdateClassPolicySource -eq 1) -and ($wuPol -and $wuPol.SetPolicyDrivenUpdateSourceForOtherUpdates -eq 0)
        if (-not $storeRouted) { return $true }
    }
    return $false
}

function Set-Pause20YCore {
    $nowUtc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    $endUtc = (Get-Date).ToUniversalTime().AddDays(7300).ToString('yyyy-MM-ddTHH:mm:ssZ')
    $uxPath = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'; $polPath = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings'
    Ensure-RegKey $uxPath; Ensure-RegKey $polPath
    Set-ItemProperty -Path $uxPath  -Name 'FlightSettingsMaxPauseDays'     -Value 7500    -Type DWord  -Force
    Set-ItemProperty -Path $uxPath  -Name 'PauseFeatureUpdatesStartTime'   -Value $nowUtc -Type String -Force
    Set-ItemProperty -Path $uxPath  -Name 'PauseFeatureUpdatesEndTime'     -Value $endUtc -Type String -Force
    Set-ItemProperty -Path $uxPath  -Name 'PauseQualityUpdatesStartTime'   -Value $nowUtc -Type String -Force
    Set-ItemProperty -Path $uxPath  -Name 'PauseQualityUpdatesEndTime'     -Value $endUtc -Type String -Force
    Set-ItemProperty -Path $uxPath  -Name 'PauseUpdatesStartTime'          -Value $nowUtc -Type String -Force
    Set-ItemProperty -Path $uxPath  -Name 'PauseUpdatesExpiryTime'         -Value $endUtc -Type String -Force
    Set-ItemProperty -Path $polPath -Name 'PausedFeatureStatus'            -Value 1       -Type DWord  -Force
    Set-ItemProperty -Path $polPath -Name 'PausedQualityStatus'            -Value 1       -Type DWord  -Force
    Set-ItemProperty -Path $polPath -Name 'PausedFeatureDate'              -Value $nowUtc -Type String -Force
    Set-ItemProperty -Path $polPath -Name 'PausedQualityDate'              -Value $nowUtc -Type String -Force
    return $endUtc
}

function Test-IsPaused {
    $ux  = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -ErrorAction SilentlyContinue
    $pol = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings' -ErrorAction SilentlyContinue
    return (($null -ne $ux.PauseUpdatesExpiryTime) -and ($pol.PausedQualityStatus -eq 1 -or $pol.PausedFeatureStatus -eq 1))
}

function Clear-PauseSettingsCore {
    $uxPath = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'; $polPath = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings'
    if (Test-Path $uxPath) { Remove-ItemProperty -Path $uxPath -Name 'PauseFeatureUpdatesStartTime','PauseFeatureUpdatesEndTime','PauseQualityUpdatesStartTime','PauseQualityUpdatesEndTime','PauseUpdatesStartTime','PauseUpdatesExpiryTime','FlightSettingsMaxPauseDays' -ErrorAction SilentlyContinue }
    if (Test-Path $polPath) {
        Set-ItemProperty -Path $polPath -Name 'PausedFeatureStatus' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $polPath -Name 'PausedQualityStatus' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
        Remove-ItemProperty -Path $polPath -Name 'PausedFeatureDate','PausedQualityDate' -ErrorAction SilentlyContinue
    }
}

function Refresh-SecurityStatus {
    $info    = Get-DefenderRuntimeInfo
    $p       = $info.Prefs
    $scanPol = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Scan' -ErrorAction SilentlyContinue
    $spyPol  = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Spynet' -ErrorAction SilentlyContinue
    $repPol  = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Reporting' -ErrorAction SilentlyContinue

    # 1. CPU & Scan Throttling
    $cpuVal = if ($p -and $null -ne $p.ScanAvgCPULoadFactor) { [int]$p.ScanAvgCPULoadFactor } elseif ($scanPol -and $null -ne $scanPol.AvgCPULoadFactor) { [int]$scanPol.AvgCPULoadFactor } else { 50 }
    $lowPri = if ($p) { [bool]$p.EnableLowCpuPriority } else { ($scanPol -and $scanPol.AvgCPULoadFactor -le 5) }
    if ($cpuVal -gt 0 -and $cpuVal -le 5 -and $lowPri) {
        Set-PillBadge $secCpuPill $secCpuBadge "Throttled ($cpuVal%)" '#ECFDF5' '#059669'
    } elseif ($cpuVal -gt 0 -and $cpuVal -lt 50) {
        Set-PillBadge $secCpuPill $secCpuBadge "Partial ($cpuVal%)" '#FFFBEB' '#D97706'
    } else {
        Set-PillBadge $secCpuPill $secCpuBadge "Default ($cpuVal%)" '#F4F4F5' '#71717A'
    }

    # 2. Idle-Only & Catch-up
    $idleOk = (($p -and $p.DisableCatchupFullScan -and $p.DisableCatchupQuickScan -and $p.ScanOnlyIfIdleEnabled) -or
               ($scanPol -and $scanPol.DisableCatchupFullScan -eq 1 -and $scanPol.DisableCatchupQuickScan -eq 1))
    if ($idleOk) { Set-PillBadge $secIdlePill $secIdleBadge "Idle Only" '#ECFDF5' '#059669' }
    else         { Set-PillBadge $secIdlePill $secIdleBadge "Default" '#F4F4F5' '#71717A' }

    # 3. Light Scan Scope (RAM)
    $ramOk = (($p -and $p.DisableArchiveScanning -and $p.DisableRemovableDriveScanning) -or
              ($scanPol -and $scanPol.DisableArchiveScanning -eq 1 -and $scanPol.DisableRemovableDriveScanning -eq 1))
    if ($ramOk) { Set-PillBadge $secRamPill $secRamBadge "RAM Saved" '#ECFDF5' '#059669' }
    else        { Set-PillBadge $secRamPill $secRamBadge "Default" '#F4F4F5' '#71717A' }

    # 4. Cloud Telemetry
    $telOk = (($p -and $p.SubmitSamplesConsent -eq 2) -or ($spyPol -and $spyPol.SubmitSamplesConsent -eq 2) -or ($repPol -and $repPol.DisableGenericRePorts -eq 1))
    if ($telOk) { Set-PillBadge $secTelPill $secTelBadge "Optimized" '#ECFDF5' '#059669' }
    else        { Set-PillBadge $secTelPill $secTelBadge "Default" '#F4F4F5' '#71717A' }

    # 5. Core Isolation (VBS & HVCI)
    $dg   = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard' -ErrorAction SilentlyContinue
    $hvci = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -ErrorAction SilentlyContinue
    $vbsOff  = ($dg -and $dg.EnableVirtualizationBasedSecurity -eq 0)
    $hvciOff = ($hvci -and $hvci.Enabled -eq 0)
    if ($vbsOff -and $hvciOff) { Set-PillBadge $secVbsPill $secVbsBadge "VBS/HVCI Off" '#ECFDF5' '#059669' }
    elseif ($vbsOff -or $hvciOff) { Set-PillBadge $secVbsPill $secVbsBadge "Partial Off" '#FFFBEB' '#D97706' }
    else { Set-PillBadge $secVbsPill $secVbsBadge "Default / On" '#F4F4F5' '#71717A' }

    # 6. Smart Folder Exclusions
    if (-not $info.ServiceRunning -or $null -eq $p) {
        Set-PillBadge $secExclPill $secExclBadge "Defender Inactive" '#FFFBEB' '#D97706'
    } else {
        $cnt = if ($p.ExclusionPath) { @($p.ExclusionPath).Count } else { 0 }
        if ($cnt -gt 0) { Set-PillBadge $secExclPill $secExclBadge "$cnt Excluded" '#EFF6FF' '#2563EB' }
        else            { Set-PillBadge $secExclPill $secExclBadge "0 Excluded" '#F4F4F5' '#71717A' }
    }
}

function Refresh-AiStatus([switch]$ForceRecall) {
    Update-AiRuntimeCache -ForceRecall:$ForceRecall
    foreach ($catId in $script:AiCatCardsUI.Keys) {
        $entry = $script:AiCatCardsUI[$catId]
        $cat   = $entry.Cat
        $cln   = 0
        foreach ($it in $cat.Items) { if (Test-AiItemClean $it) { $cln++ } }
        $tot = $cat.Items.Count
        if ($cln -eq $tot) { Set-PillBadge $entry.Pill $entry.Label "$cln/$tot Clean" '#ECFDF5' '#059669' }
        elseif ($cln -gt 0) { Set-PillBadge $entry.Pill $entry.Label "$cln/$tot Partial" '#FFFBEB' '#D97706' }
        else { Set-PillBadge $entry.Pill $entry.Label "0/$tot Clean" '#FEF2F2' '#DC2626' }
    }
    if ($script:ActiveCatId -and $aiDetailView.Visibility -eq 'Visible') {
        $cln = 0
        foreach ($row in $script:DetailCheckboxes) {
            if (Test-AiItemClean $row.Item) { $cln++; Set-PillBadge $row.Pill $row.Label "Removed / Off" '#ECFDF5' '#059669' }
            else { Set-PillBadge $row.Pill $row.Label "Active / Present" '#FEF2F2' '#DC2626' }
        }
        $tot = $script:DetailCheckboxes.Count
        if ($cln -eq $tot) { Set-PillBadge $detailCatPill $detailCatBadge "$cln/$tot Clean" '#ECFDF5' '#059669' }
        elseif ($cln -gt 0) { Set-PillBadge $detailCatPill $detailCatBadge "$cln/$tot Partial" '#FFFBEB' '#D97706' }
        else { Set-PillBadge $detailCatPill $detailCatBadge "0/$tot Clean" '#FEF2F2' '#DC2626' }
    }
}

function Refresh-AllStatus([switch]$LogOrgSources) {
    $ux            = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -ErrorAction SilentlyContinue
    $pol           = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings' -ErrorAction SilentlyContinue
    $wuPol         = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -ErrorAction SilentlyContinue
    $auPol         = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -ErrorAction SilentlyContinue
    $drvSrc        = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DriverSearching' -ErrorAction SilentlyContinue
    $isHardBlocked = Test-IsHardBlocked
    $isPaused      = ($null -ne $ux.PauseUpdatesExpiryTime) -and ($pol.PausedQualityStatus -eq 1 -or $pol.PausedFeatureStatus -eq 1)

    $isSecFull = ($wuPol.DeferFeatureUpdates -eq 1) -and ($wuPol.DeferFeatureUpdatesPeriodInDays -eq 365) -and
                 ($wuPol.DeferQualityUpdates -eq 1) -and ($wuPol.DeferQualityUpdatesPeriodInDays -eq 4) -and
                 ($wuPol.ExcludeWUDriversInQualityUpdate -eq 1) -and ($auPol.NoAutoUpdate -ne 1) -and ($auPol.AUOptions -eq 3)
    $isSecPartial = ($wuPol.DeferFeatureUpdates -eq 1) -or ($wuPol.DeferQualityUpdates -eq 1) -or
                    ($null -ne $ux.DeferFeatureUpdatesPeriodInDays) -or ($null -ne $ux.DeferQualityUpdatesPeriodInDays)

    if ($isHardBlocked -and ($isSecFull -or $isSecPartial)) { Set-PillBadge $secPill $secBadge "Overridden" '#FEF2F2' '#DC2626' }
    elseif ($isSecFull -and $isPaused) { Set-PillBadge $secPill $secBadge "Paused" '#FFFBEB' '#D97706' }
    elseif ($isSecFull) { Set-PillBadge $secPill $secBadge "Active (365d / 4d)" '#ECFDF5' '#059669' }
    elseif ($isSecPartial) {
        $fDays = if ($null -ne $wuPol.DeferFeatureUpdatesPeriodInDays) { $wuPol.DeferFeatureUpdatesPeriodInDays } elseif ($null -ne $ux.DeferFeatureUpdatesPeriodInDays) { $ux.DeferFeatureUpdatesPeriodInDays } else { '-' }
        $qDays = if ($null -ne $wuPol.DeferQualityUpdatesPeriodInDays) { $wuPol.DeferQualityUpdatesPeriodInDays } elseif ($null -ne $ux.DeferQualityUpdatesPeriodInDays) { $ux.DeferQualityUpdatesPeriodInDays } else { '-' }
        Set-PillBadge $secPill $secBadge "Partial (${fDays}d / ${qDays}d)" '#FFFBEB' '#D97706'
    } else { Set-PillBadge $secPill $secBadge "Off" '#F4F4F5' '#71717A' }

    $isManualOnly = (-not $isHardBlocked) -and ($auPol.NoAutoUpdate -eq 1)
    if ($isHardBlocked) { Set-PillBadge $pausePill $pauseBadge "Hard Blocked" '#FEF2F2' '#DC2626' }
    elseif ($isPaused -and $isManualOnly) { Set-PillBadge $pausePill $pauseBadge ("Manual + " + $ux.PauseUpdatesExpiryTime.Substring(0, [Math]::Min(10, $ux.PauseUpdatesExpiryTime.Length))) '#FFFBEB' '#D97706' }
    elseif ($isPaused) { Set-PillBadge $pausePill $pauseBadge ("Until " + $ux.PauseUpdatesExpiryTime.Substring(0, [Math]::Min(10, $ux.PauseUpdatesExpiryTime.Length))) '#FFFBEB' '#D97706' }
    elseif ($isManualOnly) { Set-PillBadge $pausePill $pauseBadge "Manual Only" '#EFF6FF' '#2563EB' }
    else { Set-PillBadge $pausePill $pauseBadge "Auto (Normal)" '#ECFDF5' '#059669' }

    if ($isHardBlocked) {
        if (Test-IsStoreBlockedByWu) { Set-PillBadge $blockPill $blockBadge "Locked (Legacy)" '#FEF2F2' '#DC2626' }
        else { Set-PillBadge $blockPill $blockBadge "Locked (Store OK)" '#FEF2F2' '#DC2626' }
    }
    else { Set-PillBadge $blockPill $blockBadge "Off" '#F4F4F5' '#71717A' }

    if (($wuPol.ExcludeWUDriversInQualityUpdate -eq 1) -or ($drvSrc.SearchOrderConfig -eq 0)) { Set-PillBadge $driverPill $driverBadge "Blocked" '#F5F3FF' '#7C3AED' }
    else { Set-PillBadge $driverPill $driverBadge "Default" '#ECFDF5' '#059669' }

    if ($wuPol.TargetReleaseVersion -eq 1 -and $wuPol.TargetReleaseVersionInfo) {
        $prod = if ($wuPol.ProductVersion) { $wuPol.ProductVersion } else { $script:OsProduct }
        Set-PillBadge $targetPill $targetBadge "$($prod.Replace('Windows ', 'Win ')) $($wuPol.TargetReleaseVersionInfo)" '#EFF6FF' '#2563EB'
    } else { Set-PillBadge $targetPill $targetBadge "Unlocked" '#F4F4F5' '#71717A' }

    $sources = Get-ManagedByOrgSources
    if ($sources.Count -eq 0) { Set-PillBadge $orgPill $orgBadge "Clean" '#ECFDF5' '#059669' }
    else {
        Set-PillBadge $orgPill $orgBadge "$($sources.Count) Policies" '#FFFBEB' '#D97706'
        if ($LogOrgSources) {
            Write-UiLog "Policy pemicu 'Managed by Organization' terdeteksi:"
            foreach ($src in $sources) { Write-UiLog "  - $src" }
        }
    }

    Refresh-DiskStatsUI
    if ($script:ActiveTab -eq 'Security') { Refresh-SecurityStatus }
    elseif ($script:ActiveTab -eq 'RemoveAI') { Refresh-AiStatus }
}

# ============================================================================
# CORE STORE-SAFE PIPELINE & UNBLOCK (UPDATES)
# ============================================================================
function Restore-ServiceAclSafe([string]$SvcName, $BackupObj) {
    $regSub = "SYSTEM\CurrentControlSet\Services\$SvcName"
    try {
        $curAcl = Get-Acl -Path "HKLM:\$regSub" -ErrorAction SilentlyContinue
        if ($curAcl -and (-not $curAcl.AreAccessRulesProtected)) { return }
        $rk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($regSub, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [System.Security.AccessControl.RegistryRights]::ChangePermissions)
        if ($rk) {
            $acl = New-Object System.Security.AccessControl.RegistrySecurity
            if ($BackupObj -and $BackupObj.Services.$SvcName -and $BackupObj.Services.$SvcName.Sddl) {
                $acl.SetSecurityDescriptorSddlForm($BackupObj.Services.$SvcName.Sddl, [System.Security.AccessControl.AccessControlSections]::Access)
            } else {
                $acl.SetSecurityDescriptorSddlForm('D:AI(A;CI;KA;;;SY)(A;CI;KA;;;BA)(A;CI;KR;;;BU)(A;CI;KR;;;AC)', [System.Security.AccessControl.AccessControlSections]::Access)
                $acl.SetAccessRuleProtection($false, $false)
            }
            $rk.SetAccessControl($acl)
            $rk.Close()
        }
    } catch {}
}

function Ensure-StoreDownloadPipeline {
    param(
        [string]$UsoStart = 'demand',
        [switch]$KeepWsusClassRouting,
        [switch]$RestartQueue,
        [switch]$ClearDoCache,
        [switch]$StartWu
    )
    $wuPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    $auPol = "$wuPol\AU"

    # 1. Bersihkan policy WU/Store yang memblokir koneksi Microsoft Store
    if (Test-Path -LiteralPath $wuPol) {
        Remove-ItemProperty -Path $wuPol -Name 'DoNotConnectToWindowsUpdateInternetLocations','DisableWindowsUpdateAccess','DisableDualScan','SetDisableUXWUAccess' -ErrorAction SilentlyContinue
        if (-not $KeepWsusClassRouting) {
            $wsUrl = (Get-ItemProperty -Path $wuPol -Name 'WUServer' -ErrorAction SilentlyContinue).WUServer
            $useWs = (Get-ItemProperty -Path $auPol -Name 'UseWUServer' -ErrorAction SilentlyContinue).UseWUServer
            if (($useWs -eq 1) -or ($wsUrl -match '127\.0\.0\.1|localhost')) {
                Remove-ItemProperty -Path $wuPol -Name 'WUServer','WUStatusServer','UpdateServiceUrlAlternate','SetPolicyDrivenUpdateSourceForFeatureUpdates','SetPolicyDrivenUpdateSourceForQualityUpdates','SetPolicyDrivenUpdateSourceForDriverUpdates','SetPolicyDrivenUpdateSourceForOtherUpdates' -ErrorAction SilentlyContinue
                if (Test-Path -LiteralPath $auPol) {
                    Remove-ItemProperty -Path $auPol -Name 'UseWUServer','UseUpdateClassPolicySource' -ErrorAction SilentlyContinue
                }
            }
        }
    }
    $cuWuPol = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\WindowsUpdate'
    if (Test-Path -LiteralPath $cuWuPol) {
        Remove-ItemProperty -Path $cuWuPol -Name 'DisableWindowsUpdateAccess' -ErrorAction SilentlyContinue
        Remove-EmptyRegKey $cuWuPol
    }
    foreach ($sp in @('HKLM:\SOFTWARE\Policies\Microsoft\WindowsStore','HKCU:\SOFTWARE\Policies\Microsoft\WindowsStore')) {
        if (Test-Path -LiteralPath $sp) {
            Remove-ItemProperty -Path $sp -Name 'RemoveWindowsStore','DisableStoreApps' -ErrorAction SilentlyContinue
            Remove-EmptyRegKey $sp
        }
    }

    # Pastikan rute Store (OtherUpdates=0) aktif jika mode Fake WSUS dipertahankan
    if ($KeepWsusClassRouting) {
        Ensure-RegKey $wuPol; Ensure-RegKey $auPol
        Set-ItemProperty -Path $auPol -Name 'UseUpdateClassPolicySource'                    -Value 1 -Type DWord -Force
        Set-ItemProperty -Path $wuPol -Name 'SetPolicyDrivenUpdateSourceForOtherUpdates'    -Value 0 -Type DWord -Force
    }

    # 2. Bersihkan IFEO trap lama yang mengganggu WUA / Store
    foreach ($exe in @('UsoClient.exe','MoUsoCoreWorker.exe')) {
        $ip = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\$exe"
        if (Test-Path -LiteralPath $ip) {
            Remove-ItemProperty -Path $ip -Name 'Debugger' -ErrorAction SilentlyContinue
            Remove-EmptyRegKey $ip
        }
    }

    # 3. Buka kunci ACL service wajib Store bila sempat terkunci oleh Hard Block lama
    $bk = if (Test-Path -LiteralPath $script:BackupFile) { Get-Content -LiteralPath $script:BackupFile -Raw | ConvertFrom-Json } else { $null }
    foreach ($s in @('wuauserv','UsoSvc','DoSvc','BITS','InstallService','ClipSVC','CryptSvc','LicenseManager')) {
        Restore-ServiceAclSafe -SvcName $s -BackupObj $bk
    }

    # 4. Sinkronkan Registry + SCM (sc.exe config), bersihkan PolicyState, aktifkan task InstallService
    $usoSc  = if ($UsoStart -ieq 'auto') { 'auto' } else { 'demand' }
    $usoReg = if ($UsoStart -ieq 'auto') { 2 } else { 3 }
    $doClearFlag = if ($ClearDoCache) { '$true' } else { '$false' }
    $doRestartFlag = if ($RestartQueue) { '$true' } else { '$false' }
    $doStartWuFlag = if ($StartWu) { '$true' } else { '$false' }

    $sysStoreScript = @"
`$usoSc = '$usoSc'
`$usoReg = $usoReg
`$clearDo = $doClearFlag
`$restartQ = $doRestartFlag
`$startWu = $doStartWuFlag
`$svcMap = @(
    @{ Name='wuauserv';       Reg=3; Sc='demand' },
    @{ Name='DoSvc';          Reg=3; Sc='demand' },
    @{ Name='BITS';           Reg=3; Sc='demand' },
    @{ Name='UsoSvc';         Reg=`$usoReg; Sc=`$usoSc },
    @{ Name='InstallService'; Reg=3; Sc='demand' },
    @{ Name='ClipSVC';        Reg=3; Sc='demand' },
    @{ Name='CryptSvc';       Reg=2; Sc='auto'   },
    @{ Name='LicenseManager'; Reg=3; Sc='demand' }
)
foreach (`$item in `$svcMap) {
    `$n = `$item.Name
    `$p = "HKLM:\SYSTEM\CurrentControlSet\Services\`$n"
    if (-not (Test-Path -LiteralPath `$p)) { continue }
    try {
        `$cur = (Get-ItemProperty -Path `$p -Name 'Start' -ErrorAction SilentlyContinue).Start
        if (`$cur -eq 4 -or (`$n -eq 'UsoSvc' -and `$cur -ne `$item.Reg) -or (`$n -eq 'CryptSvc' -and `$cur -ne 2)) {
            Set-ItemProperty -Path `$p -Name 'Start' -Value `$item.Reg -Type DWord -Force -ErrorAction SilentlyContinue
            & sc.exe config `$n 'start=' `$item.Sc 2>&1 | Out-Null
        }
    } catch {}
}
if (`$restartQ) {
    foreach (`$rs in @('InstallService','DoSvc','UsoSvc','wuauserv','BITS')) {
        Stop-Service -Name `$rs -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 500
} else {
    Stop-Service -Name 'UsoSvc' -Force -ErrorAction SilentlyContinue
}
`$psKey = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\PolicyState'
if (Test-Path -LiteralPath `$psKey) {
    Remove-Item -LiteralPath `$psKey -Recurse -Force -ErrorAction SilentlyContinue
}
if (`$clearDo) {
    try { Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue | Out-Null } catch {}
    `$doDir = Join-Path `$env:WINDIR 'SoftwareDistribution\DeliveryOptimization'
    if (Test-Path -LiteralPath `$doDir) {
        Get-ChildItem -LiteralPath `$doDir -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
}
`$itCnt = 0
Get-ScheduledTask -TaskPath '\Microsoft\Windows\InstallService\' -ErrorAction SilentlyContinue | ForEach-Object {
    if (`$_.State -eq 'Disabled') {
        try { Enable-ScheduledTask -TaskPath `$_.TaskPath -TaskName `$_.TaskName -ErrorAction Stop | Out-Null; `$itCnt++ } catch {}
    }
}
foreach (`$ss in @('CryptSvc','DoSvc','InstallService')) {
    Start-Service -Name `$ss -ErrorAction SilentlyContinue
}
if (`$restartQ) {
    Start-Service -Name 'BITS' -ErrorAction SilentlyContinue
}
if (`$startWu) {
    Start-Service -Name 'wuauserv' -ErrorAction SilentlyContinue
}
if (`$usoSc -eq 'auto') { Start-Service -Name 'UsoSvc' -ErrorAction SilentlyContinue }
`$log.Add("Pipeline Microsoft Store sehat (wuauserv/DoSvc/BITS/InstallService OK, InstallService tasks dipulihkan: `$itCnt).")
"@
    foreach ($line in (Invoke-AsSystem $sysStoreScript)) { Write-UiLog "  $line" }
    Start-Process -FilePath 'gpupdate.exe' -ArgumentList '/force' -Wait -WindowStyle Hidden -ErrorAction SilentlyContinue
}

function Invoke-HardUnblockCore {
    foreach ($exe in $script:IfeoTargets) {
        $ip = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\$exe"
        if (Test-Path $ip) { Remove-ItemProperty -Path $ip -Name 'Debugger' -ErrorAction SilentlyContinue; Remove-EmptyRegKey $ip }
    }
    Write-UiLog "IFEO Process Trap dibersihkan."

    $wuPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; $auPol = "$wuPol\AU"
    if (Test-Path $auPol) { Remove-Item -Path $auPol -Recurse -Force -ErrorAction SilentlyContinue }
    if (Test-Path $wuPol) {
        Remove-ItemProperty -Path $wuPol -Name 'WUServer','WUStatusServer','UpdateServiceUrlAlternate','DoNotConnectToWindowsUpdateInternetLocations','DisableWindowsUpdateAccess','SetDisableUXWUAccess','DisableOSUpgrade','DisableDualScan','SetPolicyDrivenUpdateSourceForFeatureUpdates','SetPolicyDrivenUpdateSourceForQualityUpdates','SetPolicyDrivenUpdateSourceForDriverUpdates','SetPolicyDrivenUpdateSourceForOtherUpdates' -ErrorAction SilentlyContinue
        Remove-EmptyRegKey $wuPol
    }

    $bk = if (Test-Path -LiteralPath $script:BackupFile) { Get-Content -LiteralPath $script:BackupFile -Raw | ConvertFrom-Json } else { $null }
    foreach ($s in $script:HardSvcs) {
        Restore-ServiceAclSafe -SvcName $s -BackupObj $bk
    }

    if ((-not $bk) -or ($bk.SetPauseByHardBlock -eq $true)) {
        Clear-PauseSettingsCore
    }

    $backupEsc = $script:BackupFile.Replace("'", "''")
    $sysUnblockScript = @"
`$backupFile = '$backupEsc'
`$bk = if (Test-Path -LiteralPath `$backupFile) { Get-Content -LiteralPath `$backupFile -Raw | ConvertFrom-Json } else { `$null }
`$defaults = @{ 'wuauserv'=3; 'UsoSvc'=2; 'WaaSMedicSvc'=3; 'DoSvc'=3; 'uhssvc'=3 }
`$defaultWaaSFA = [byte[]](0x84,0x03,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x03,0x00,0x00,0x00,0x14,0x00,0x00,0x00,0x01,0x00,0x00,0x00,0xc0,0xd4,0x01,0x00,0x01,0x00,0x00,0x00,0xe0,0x93,0x04,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00)
foreach (`$s in `$defaults.Keys) {
    `$p = "HKLM:\SYSTEM\CurrentControlSet\Services\`$s"; if (-not (Test-Path `$p)) { continue }
    try {
        `$st = if (`$bk -and `$bk.Services.`$s -and `$null -ne `$bk.Services.`$s.Start -and [int]`$bk.Services.`$s.Start -ne 4) { [int]`$bk.Services.`$s.Start } else { `$defaults[`$s] }
        `$scMode = if (`$st -eq 2) { 'auto' } else { 'demand' }
        Set-ItemProperty -Path `$p -Name 'Start' -Value `$st -Type DWord -Force -ErrorAction Stop
        & sc.exe config `$s 'start=' `$scMode 2>&1 | Out-Null
        if (`$bk -and `$bk.Services.`$s -and `$bk.Services.`$s.FailureActions) { Set-ItemProperty -Path `$p -Name 'FailureActions' -Value ([byte[]]`$bk.Services.`$s.FailureActions) -Type Binary -Force -ErrorAction SilentlyContinue }
        elseif (`$s -eq 'WaaSMedicSvc') { Set-ItemProperty -Path `$p -Name 'FailureActions' -Value `$defaultWaaSFA -Type Binary -Force -ErrorAction SilentlyContinue }
        `$log.Add("Service [OK] Dipulihkan (Reg+SCM): `$s (Start=`$st)")
    } catch { `$log.Add("Service [WARN] `$s : " + `$_.Exception.Message) }
}
`$tCount = 0
if (`$bk -and `$bk.EnabledTasks -and `$bk.EnabledTasks.Count -gt 0) {
    foreach (`$full in `$bk.EnabledTasks) { `$idx = `$full.LastIndexOf('\'); try { Enable-ScheduledTask -TaskPath `$full.Substring(0, `$idx + 1) -TaskName `$full.Substring(`$idx + 1) -ErrorAction Stop | Out-Null; `$tCount++ } catch {} }
} else {
    foreach (`$tp in @('\Microsoft\Windows\WindowsUpdate\','\Microsoft\Windows\UpdateOrchestrator\','\Microsoft\Windows\WaaSMedic\')) {
        Get-ScheduledTask -TaskPath `$tp -ErrorAction SilentlyContinue | ForEach-Object { try { Enable-ScheduledTask -TaskPath `$_.TaskPath -TaskName `$_.TaskName -ErrorAction Stop | Out-Null; `$tCount++ } catch {} }
    }
}
`$log.Add("Scheduled Tasks diaktifkan kembali: `$tCount task.")
"@
    foreach ($line in (Invoke-AsSystem $sysUnblockScript)) { Write-UiLog "  $line" }
    Ensure-StoreDownloadPipeline -UsoStart 'auto' -RestartQueue -StartWu
    if (Test-Path "$env:WINDIR\System32\UsoClient.exe") { Start-Process -FilePath "$env:WINDIR\System32\UsoClient.exe" -ArgumentList 'RefreshSettings' -WindowStyle Hidden -ErrorAction SilentlyContinue }
    if (Test-Path -LiteralPath $script:BackupFile) { Remove-Item -LiteralPath $script:BackupFile -Force -ErrorAction SilentlyContinue }
}

# ============================================================================
# AKSI TAB 1: UPDATES
# ============================================================================
$btnSecApply.Add_Click({
    $needUnblock = Test-IsHardBlocked
    if ($needUnblock) {
        if ([System.Windows.MessageBox]::Show("Hard Block Total sedang aktif. Profil Security Update perlu membuka Hard Block & Pause agar patch keamanan masuk.`n`nLanjutkan?", "Konfirmasi Security Update", 'YesNo', 'Question') -ne 'Yes') { return }
    }
    Set-AllButtonsEnabled $false
    try {
        Write-UiLog "=== MENERAPKAN PROFIL SECURITY UPDATE ONLY (CTT WINUTIL v26.11.13) ==="
        if ($needUnblock) { Invoke-HardUnblockCore }
        if (Test-IsPaused) { Clear-PauseSettingsCore; Write-UiLog "Status Pause dibersihkan agar Security Update berjalan." }

        $wuPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; $auPol = "$wuPol\AU"
        $metaPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Device Metadata'
        $drvPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DriverSearching'
        $doCfg = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DeliveryOptimization\Config'
        $uxSet = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'

        Remove-ItemProperty -Path $auPol -Name 'NoAutoUpdate','UseWUServer','UseUpdateClassPolicySource' -ErrorAction SilentlyContinue
        Remove-ItemProperty -Path $doCfg -Name 'DODownloadMode' -ErrorAction SilentlyContinue
        Remove-ItemProperty -Path $wuPol -Name 'DisableWindowsUpdateAccess','DoNotConnectToWindowsUpdateInternetLocations','DisableDualScan','SetDisableUXWUAccess','SetPolicyDrivenUpdateSourceForFeatureUpdates','SetPolicyDrivenUpdateSourceForQualityUpdates','SetPolicyDrivenUpdateSourceForDriverUpdates','SetPolicyDrivenUpdateSourceForOtherUpdates' -ErrorAction SilentlyContinue
        $curWs = (Get-ItemProperty -Path $wuPol -Name 'WUServer' -ErrorAction SilentlyContinue).WUServer
        if ($curWs -match '127\.0\.0\.1|localhost') {
            Remove-ItemProperty -Path $wuPol -Name 'WUServer','WUStatusServer','UpdateServiceUrlAlternate' -ErrorAction SilentlyContinue
        }

        foreach ($tp in @('\Microsoft\Windows\InstallService\*','\Microsoft\Windows\UpdateOrchestrator\*','\Microsoft\Windows\UpdateAssistant\*','\Microsoft\Windows\WaaSMedic\*','\Microsoft\Windows\WindowsUpdate\*','\Microsoft\WindowsUpdate\*')) {
            Get-ScheduledTask -TaskPath $tp -ErrorAction SilentlyContinue | Enable-ScheduledTask -ErrorAction SilentlyContinue | Out-Null
        }

        Ensure-RegKey $metaPol; Ensure-RegKey $drvPol; Ensure-RegKey $wuPol; Ensure-RegKey $auPol
        Set-ItemProperty -Path $metaPol -Name 'PreventDeviceMetadataFromNetwork'  -Value 1   -Type DWord -Force
        Set-ItemProperty -Path $drvPol  -Name 'DontPromptForWindowsUpdate'        -Value 1   -Type DWord -Force
        Set-ItemProperty -Path $drvPol  -Name 'DontSearchWindowsUpdate'           -Value 1   -Type DWord -Force
        Set-ItemProperty -Path $drvPol  -Name 'DriverUpdateWizardWuSearchEnabled' -Value 0   -Type DWord -Force
        Set-ItemProperty -Path $wuPol   -Name 'ExcludeWUDriversInQualityUpdate'   -Value 1   -Type DWord -Force
        Set-ItemProperty -Path $wuPol   -Name 'DeferFeatureUpdates'               -Value 1   -Type DWord -Force
        Set-ItemProperty -Path $wuPol   -Name 'DeferFeatureUpdatesPeriodInDays'   -Value 365 -Type DWord -Force
        Set-ItemProperty -Path $wuPol   -Name 'DeferQualityUpdates'               -Value 1   -Type DWord -Force
        Set-ItemProperty -Path $wuPol   -Name 'DeferQualityUpdatesPeriodInDays'   -Value 4   -Type DWord -Force
        if (Test-Path $uxSet) { Remove-ItemProperty -Path $uxSet -Name 'BranchReadinessLevel','DeferFeatureUpdatesPeriodInDays','DeferQualityUpdatesPeriodInDays' -ErrorAction SilentlyContinue }

        Remove-ItemProperty -Path $auPol -Name 'NoAutoRebootWithLoggedOnUsers' -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $auPol -Name 'AUOptions'         -Value 3 -Type DWord -Force
        Set-ItemProperty -Path $auPol -Name 'AUPowerManagement' -Value 0 -Type DWord -Force

        Ensure-StoreDownloadPipeline -UsoStart 'auto'
        if (Test-Path "$env:WINDIR\System32\UsoClient.exe") { Start-Process -FilePath "$env:WINDIR\System32\UsoClient.exe" -ArgumentList 'RefreshSettings' -WindowStyle Hidden -ErrorAction SilentlyContinue }
        Write-UiLog "BERHASIL: Security Update Only (CTT WinUtil v26.11.13) aktif! Microsoft Store tetap berjalan normal."
        if ($script:OsEdition -match 'Home|Core') { Write-UiLog "Catatan: Edisi Home/Core umumnya mengabaikan policy deferral & AUOptions (berlaku penuh di Pro/Ent/Edu)." }
    } catch { Write-UiLog "ERROR Apply Security Update: $($_.Exception.Message)" }
    finally { Refresh-AllStatus; Set-AllButtonsEnabled $true }
})

$btnSecReset.Add_Click({
    Set-AllButtonsEnabled $false
    try {
        $wuPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; $auPol = "$wuPol\AU"
        $metaPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Device Metadata'
        $drvPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DriverSearching'
        $doCfg = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DeliveryOptimization\Config'
        $uxSet = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'

        if (Test-Path $wuPol) { Remove-ItemProperty -Path $wuPol -Name 'DeferFeatureUpdates','DeferFeatureUpdatesPeriodInDays','DeferQualityUpdates','DeferQualityUpdatesPeriodInDays','ExcludeWUDriversInQualityUpdate' -ErrorAction SilentlyContinue }
        if ((Test-Path $auPol) -and (-not (Test-IsHardBlocked))) { Remove-ItemProperty -Path $auPol -Name 'NoAutoUpdate','AUOptions','NoAutoRebootWithLoggedOnUsers','AUPowerManagement' -ErrorAction SilentlyContinue; Remove-EmptyRegKey $auPol }
        if (Test-Path $wuPol)   { Remove-EmptyRegKey $wuPol }
        if (Test-Path $metaPol) { Remove-ItemProperty -Path $metaPol -Name 'PreventDeviceMetadataFromNetwork' -ErrorAction SilentlyContinue; Remove-EmptyRegKey $metaPol }
        if (Test-Path $drvPol)  { Remove-ItemProperty -Path $drvPol -Name 'DontPromptForWindowsUpdate','DontSearchWindowsUpdate','DriverUpdateWizardWuSearchEnabled' -ErrorAction SilentlyContinue; Remove-EmptyRegKey $drvPol }
        if (Test-Path $doCfg)   { Remove-ItemProperty -Path $doCfg -Name 'DODownloadMode' -ErrorAction SilentlyContinue }
        if (Test-Path $uxSet)   { Remove-ItemProperty -Path $uxSet -Name 'BranchReadinessLevel','DeferFeatureUpdatesPeriodInDays','DeferQualityUpdatesPeriodInDays' -ErrorAction SilentlyContinue }
        if ((-not (Test-IsHardBlocked)) -and (Test-Path "$env:WINDIR\System32\UsoClient.exe")) { Start-Process -FilePath "$env:WINDIR\System32\UsoClient.exe" -ArgumentList 'RefreshSettings' -WindowStyle Hidden -ErrorAction SilentlyContinue }
        Write-UiLog "BERHASIL: Profil Security Update (CTT WinUtil) dihapus bersih."
    } catch { Write-UiLog "ERROR Reset Security Update: $($_.Exception.Message)" }
    finally { Refresh-AllStatus; Set-AllButtonsEnabled $true }
})

function Invoke-ManualOnlyCore([switch]$AlsoPause20Y) {
    # Lapis 1: Policy ADMX murni (NoAutoUpdate=1 TANPA AUOptions agar tidak memicu background scan)
    $wuPol   = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    $auPol   = "$wuPol\AU"
    $uxSet   = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'
    $polPath = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings'
    Ensure-RegKey $wuPol; Ensure-RegKey $auPol; Ensure-RegKey $uxSet; Ensure-RegKey $polPath

    Remove-ItemProperty -Path $auPol -Name 'AUOptions','ScheduledInstallDay','ScheduledInstallTime' -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $auPol -Name 'NoAutoUpdate'                    -Value 1 -Type DWord -Force
    Set-ItemProperty -Path $auPol -Name 'NoAutoRebootWithLoggedOnUsers'   -Value 1 -Type DWord -Force
    Set-ItemProperty -Path $auPol -Name 'AlwaysAutoRebootAtScheduledTime' -Value 0 -Type DWord -Force
    Set-ItemProperty -Path $auPol -Name 'AUPowerManagement'               -Value 0 -Type DWord -Force
    Set-ItemProperty -Path $uxSet -Name 'AllowAutoWindowsUpdateDownloadOverMeteredNetwork' -Value 0 -Type DWord -Force
    Set-ItemProperty -Path $uxSet -Name 'IsContinuousInnovationOptedIn'                    -Value 0 -Type DWord -Force

    # Lapis 2: Hentikan UsoSvc/wuauserv via SYSTEM SEBELUM menulis Pause/PolicyState & matikan 7 task background auto-scan
    $nowUtc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    $endUtc = (Get-Date).ToUniversalTime().AddDays(7300).ToString('yyyy-MM-ddTHH:mm:ssZ')
    $doPauseFlag = if ($AlsoPause20Y) { '$true' } else { '$false' }

    $sysManualScript = @"
Stop-Service -Name 'UsoSvc' -Force -ErrorAction SilentlyContinue
Stop-Service -Name 'wuauserv' -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 350

`$psKey = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\PolicyState'
if (Test-Path -LiteralPath `$psKey) { Remove-Item -LiteralPath `$psKey -Recurse -Force -ErrorAction SilentlyContinue; `$log.Add("Cache PolicyState disegarkan.") }

if ($doPauseFlag) {
    `$ux  = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'
    `$pol = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings'
    if (-not (Test-Path `$ux))  { New-Item -Path `$ux  -Force | Out-Null }
    if (-not (Test-Path `$pol)) { New-Item -Path `$pol -Force | Out-Null }
    Set-ItemProperty -Path `$ux  -Name 'FlightSettingsMaxPauseDays'   -Value 7500      -Type DWord  -Force
    Set-ItemProperty -Path `$ux  -Name 'PauseFeatureUpdatesStartTime' -Value '$nowUtc' -Type String -Force
    Set-ItemProperty -Path `$ux  -Name 'PauseFeatureUpdatesEndTime'   -Value '$endUtc' -Type String -Force
    Set-ItemProperty -Path `$ux  -Name 'PauseQualityUpdatesStartTime' -Value '$nowUtc' -Type String -Force
    Set-ItemProperty -Path `$ux  -Name 'PauseQualityUpdatesEndTime'   -Value '$endUtc' -Type String -Force
    Set-ItemProperty -Path `$ux  -Name 'PauseUpdatesStartTime'        -Value '$nowUtc' -Type String -Force
    Set-ItemProperty -Path `$ux  -Name 'PauseUpdatesExpiryTime'       -Value '$endUtc' -Type String -Force
    Set-ItemProperty -Path `$pol -Name 'PausedFeatureStatus'          -Value 1         -Type DWord  -Force
    Set-ItemProperty -Path `$pol -Name 'PausedQualityStatus'          -Value 1         -Type DWord  -Force
    Set-ItemProperty -Path `$pol -Name 'PausedFeatureDate'            -Value '$nowUtc' -Type String -Force
    Set-ItemProperty -Path `$pol -Name 'PausedQualityDate'            -Value '$nowUtc' -Type String -Force
    `$log.Add("Pause 20 Tahun ditulis saat UsoSvc berhenti (hingga $($endUtc.Substring(0,10))).")
}

`$targets = @(
    @{ Path='\Microsoft\Windows\WindowsUpdate\';      Name='Scheduled Start' },
    @{ Path='\Microsoft\Windows\UpdateOrchestrator\'; Name='Schedule Scan' },
    @{ Path='\Microsoft\Windows\UpdateOrchestrator\'; Name='Schedule Scan Static Task' },
    @{ Path='\Microsoft\Windows\UpdateOrchestrator\'; Name='Schedule Work' },
    @{ Path='\Microsoft\Windows\UpdateOrchestrator\'; Name='Schedule Maintenance Work' },
    @{ Path='\Microsoft\Windows\UpdateOrchestrator\'; Name='UpdateModelTask' },
    @{ Path='\Microsoft\Windows\UpdateOrchestrator\'; Name='Refresh Settings' }
)
`$dis = 0
foreach (`$t in `$targets) {
    `$obj = Get-ScheduledTask -TaskPath `$t.Path -TaskName `$t.Name -ErrorAction SilentlyContinue
    if (`$obj) {
        try { Disable-ScheduledTask -TaskPath `$t.Path -TaskName `$t.Name -ErrorAction Stop | Out-Null; `$dis++ } catch {}
    }
}
`$log.Add("Task background auto-scan dinonaktifkan (via SYSTEM): `$dis task.")
"@
    foreach ($line in (Invoke-AsSystem $sysManualScript)) { Write-UiLog "  $line" }

    # Lapis 3: Pastikan service inti & jalur Microsoft Store sehat (tanpa mengaktifkan auto-update) & muat ulang policy
    Ensure-StoreDownloadPipeline -UsoStart 'demand' -RestartQueue
    if (Test-Path "$env:WINDIR\System32\UsoClient.exe") { Start-Process -FilePath "$env:WINDIR\System32\UsoClient.exe" -ArgumentList 'RefreshSettings' -WindowStyle Hidden -ErrorAction SilentlyContinue }
    return $endUtc.Substring(0, 10)
}

$btnPause.Add_Click({
    Set-AllButtonsEnabled $false
    try {
        if (Test-IsHardBlocked) { Write-UiLog "PERINGATAN: Hard Block sedang aktif. Jalankan Unblock dulu."; return }
        Write-UiLog "=== MENGAKTIFKAN PAUSE 20 TAHUN + MANUAL UPDATE ONLY (STORE-SAFE) ==="
        $untilDate = Invoke-ManualOnlyCore -AlsoPause20Y
        Write-UiLog "BERHASIL: Windows Update langsung di-Pause hingga $untilDate + Mode Manual Only aktif (MS Store tetap lancar)."
        Write-UiLog "Tips: Jika jendela Settings Windows sedang terbuka, tutup lalu buka ulang agar tanggal Pause tampil."
    } catch { Write-UiLog "ERROR Pause: $($_.Exception.Message)" }
    finally { Refresh-AllStatus; Set-AllButtonsEnabled $true }
})

$btnManualUpd.Add_Click({
    Set-AllButtonsEnabled $false
    try {
        if (Test-IsHardBlocked) { Write-UiLog "PERINGATAN: Hard Block sedang aktif. Jalankan Unblock dulu agar tombol Check for updates bisa dipakai."; return }
        Write-UiLog "=== MENGAKTIFKAN MODE MANUAL UPDATE ONLY (3-LAPIS ANTI BALIK OTOMATIS) ==="
        if (Test-IsPaused) { Clear-PauseSettingsCore; Write-UiLog "Status Pause dilepas agar tombol Check for updates langsung aktif." }
        [void](Invoke-ManualOnlyCore)
        Write-UiLog "BERHASIL: Manual Update Only aktif (NoAutoUpdate=1 + background scan task OFF + MS Store tetap lancar)."
        Write-UiLog "Windows tidak akan cek/download otomatis; klik 'Check for updates' di Settings kapan pun Anda mau update."
    } catch { Write-UiLog "ERROR Manual Update: $($_.Exception.Message)" }
    finally { Refresh-AllStatus; Set-AllButtonsEnabled $true }
})

$btnUnpause.Add_Click({
    Set-AllButtonsEnabled $false
    try {
        if (Test-IsPaused) {
            Write-UiLog "=== MELEPAS PAUSE (TETAP MEMPERTAHANKAN MODE MANUAL ONLY) ==="
            $sysUnpauseOnly = @'
Stop-Service -Name 'UsoSvc' -Force -ErrorAction SilentlyContinue
Stop-Service -Name 'wuauserv' -Force -ErrorAction SilentlyContinue
$psKey = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\PolicyState'
if (Test-Path -LiteralPath $psKey) { Remove-Item -LiteralPath $psKey -Recurse -Force -ErrorAction SilentlyContinue }
'@
            foreach ($line in (Invoke-AsSystem $sysUnpauseOnly)) { Write-UiLog "  $line" }
            Clear-PauseSettingsCore
            if (-not (Test-IsHardBlocked)) {
                [void](Invoke-ManualOnlyCore)
            }
            Write-UiLog "BERHASIL: Pause dilepas. Mode Manual Only TETAP AKTIF (auto-update tetap mati & MS Store sehat; klik Resume lagi jika ingin kembali ke Auto normal)."
            return
        }

        $auPolCheck = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -Name 'NoAutoUpdate' -ErrorAction SilentlyContinue
        if ($auPolCheck -and $auPolCheck.NoAutoUpdate -eq 1 -and (-not (Test-IsHardBlocked))) {
            if ([System.Windows.MessageBox]::Show("Status Pause sudah nonaktif dan saat ini mode Manual Only sedang aktif.`n`nApakah Anda ingin mengembalikan Windows Update ke mode AUTO UPDATE otomatis normal?", "Kembali ke Auto Update?", 'YesNo', 'Question') -ne 'Yes') {
                Write-UiLog "Dibatalkan: Mode Manual Only tetap dipertahankan."
                return
            }
            $auPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
            $wuPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
            if (Test-Path $auPol) {
                Remove-ItemProperty -Path $auPol -Name 'NoAutoUpdate','AUOptions','NoAutoRebootWithLoggedOnUsers','AlwaysAutoRebootAtScheduledTime','AUPowerManagement' -ErrorAction SilentlyContinue
                Remove-EmptyRegKey $auPol
            }
            if (Test-Path $wuPol) { Remove-EmptyRegKey $wuPol }

            $sysResumeTasks = @'
Stop-Service -Name 'UsoSvc' -Force -ErrorAction SilentlyContinue
Stop-Service -Name 'wuauserv' -Force -ErrorAction SilentlyContinue
$psKey = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\PolicyState'
if (Test-Path -LiteralPath $psKey) { Remove-Item -LiteralPath $psKey -Recurse -Force -ErrorAction SilentlyContinue }
$targets = @(
    @{ Path='\Microsoft\Windows\WindowsUpdate\';      Name='Scheduled Start' },
    @{ Path='\Microsoft\Windows\UpdateOrchestrator\'; Name='Schedule Scan' },
    @{ Path='\Microsoft\Windows\UpdateOrchestrator\'; Name='Schedule Scan Static Task' },
    @{ Path='\Microsoft\Windows\UpdateOrchestrator\'; Name='Schedule Work' },
    @{ Path='\Microsoft\Windows\UpdateOrchestrator\'; Name='Schedule Maintenance Work' },
    @{ Path='\Microsoft\Windows\UpdateOrchestrator\'; Name='UpdateModelTask' },
    @{ Path='\Microsoft\Windows\UpdateOrchestrator\'; Name='Refresh Settings' }
)
$en = 0
foreach ($t in $targets) {
    $obj = Get-ScheduledTask -TaskPath $t.Path -TaskName $t.Name -ErrorAction SilentlyContinue
    if ($obj) {
        try { Enable-ScheduledTask -TaskPath $t.Path -TaskName $t.Name -ErrorAction Stop | Out-Null; $en++ } catch {}
    }
}
$log.Add("Task auto-scan diaktifkan kembali: $en task.")
'@
            foreach ($line in (Invoke-AsSystem $sysResumeTasks)) { Write-UiLog "  $line" }
            Ensure-StoreDownloadPipeline -UsoStart 'auto' -RestartQueue -StartWu
            if (Test-Path "$env:WINDIR\System32\UsoClient.exe") { Start-Process -FilePath "$env:WINDIR\System32\UsoClient.exe" -ArgumentList 'RefreshSettings' -WindowStyle Hidden -ErrorAction SilentlyContinue }
            Write-UiLog "BERHASIL: Manual Only dinonaktifkan (kembali ke Auto Update normal & MS Store sehat)."
        } else {
            Write-UiLog "Info: Windows Update sudah dalam mode Auto normal."
        }
    }
    catch { Write-UiLog "ERROR Resume: $($_.Exception.Message)" }
    finally { Refresh-AllStatus; Set-AllButtonsEnabled $true }
})

$btnHardBlock.Add_Click({
    if ([System.Windows.MessageBox]::Show("HARD BLOCK (Store-Safe) akan memblokir total Windows OS Update (Feature, Quality, Driver, OS Upgrade) dengan 5 lapis:`n- WSUS Class Routing (OS->127.0.0.1, Store/Other->Internet)`n- Pause OS Update 20 Tahun (aman untuk Win Home & Pro)`n- Nonaktifkan Scheduled Task WU/USO/WaaSMedic`n- Kunci service self-heal (WaaSMedicSvc/uhssvc) + IFEO Nag Trap`n- Jalur Microsoft Store (wuauserv/DoSvc/BITS/InstallService) TETAP AKTIF agar Store bisa download normal.`n`nLanjutkan?", "Konfirmasi Hard Block (Store-Safe)", 'YesNo', 'Warning') -ne 'Yes') { return }
    Set-AllButtonsEnabled $false
    try {
        Write-UiLog "=== MEMULAI HARD BLOCK 5-LAYER (STORE-SAFE) ==="
        if (-not (Test-Path $script:BackupDir)) { New-Item -Path $script:BackupDir -ItemType Directory -Force | Out-Null }
        $wasPaused = Test-IsPaused
        $setPauseFlag = if (-not $wasPaused) { '$true' } else { '$false' }
        foreach ($s in @('WaaSMedicSvc','uhssvc')) { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue }
        $backupEsc = $script:BackupFile.Replace("'", "''")
        $sysBlockScript = @"
`$backupFile = '$backupEsc'
`$allSvcs = @('wuauserv','UsoSvc','WaaSMedicSvc','DoSvc','uhssvc')
`$lockSvcs = @('WaaSMedicSvc','uhssvc')
`$taskPaths = @('\Microsoft\Windows\WindowsUpdate\','\Microsoft\Windows\UpdateOrchestrator\','\Microsoft\Windows\WaaSMedic\')
if (-not (Test-Path -LiteralPath `$backupFile)) {
    `$bk = @{ Services = @{}; EnabledTasks = @(); SetPauseByHardBlock = $setPauseFlag }
    foreach (`$s in `$allSvcs) {
        `$p = "HKLM:\SYSTEM\CurrentControlSet\Services\`$s"
        if (Test-Path `$p) { `$props = Get-ItemProperty -Path `$p -ErrorAction SilentlyContinue; `$sddl = (Get-Acl -Path `$p -ErrorAction SilentlyContinue).Sddl; `$fa = if (`$props.FailureActions) { [int[]]`$props.FailureActions } else { `$null }; `$bk.Services[`$s] = @{ Start = `$props.Start; FailureActions = `$fa; Sddl = `$sddl } }
    }
    foreach (`$tp in `$taskPaths) { Get-ScheduledTask -TaskPath `$tp -ErrorAction SilentlyContinue | Where-Object { `$_.State -ne 'Disabled' } | ForEach-Object { `$bk.EnabledTasks += (`$_.TaskPath + `$_.TaskName) } }
    `$bk | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath `$backupFile -Encoding UTF8
}
`$zeroFA = New-Object byte[] 44
foreach (`$s in `$lockSvcs) {
    `$p = "HKLM:\SYSTEM\CurrentControlSet\Services\`$s"; if (-not (Test-Path `$p)) { continue }
    try {
        Set-ItemProperty -Path `$p -Name 'Start' -Value 4 -Type DWord -Force -ErrorAction Stop
        & sc.exe config `$s 'start=' disabled 2>&1 | Out-Null
        Set-ItemProperty -Path `$p -Name 'FailureActions' -Value `$zeroFA -Type Binary -Force -ErrorAction SilentlyContinue
        `$rk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Services\`$s", [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [System.Security.AccessControl.RegistryRights]::ChangePermissions)
        `$acl = New-Object System.Security.AccessControl.RegistrySecurity; `$acl.SetAccessRuleProtection(`$true, `$false)
        `$inh = [System.Security.AccessControl.InheritanceFlags]::ContainerInherit; `$prop = [System.Security.AccessControl.PropagationFlags]::None; `$allow = [System.Security.AccessControl.AccessControlType]::Allow
        `$acl.AddAccessRule((New-Object System.Security.AccessControl.RegistryAccessRule('NT AUTHORITY\SYSTEM', [System.Security.AccessControl.RegistryRights]::ReadKey, `$inh, `$prop, `$allow)))
        `$acl.AddAccessRule((New-Object System.Security.AccessControl.RegistryAccessRule('NT SERVICE\TrustedInstaller', [System.Security.AccessControl.RegistryRights]::ReadKey, `$inh, `$prop, `$allow)))
        `$acl.AddAccessRule((New-Object System.Security.AccessControl.RegistryAccessRule('BUILTIN\Users', [System.Security.AccessControl.RegistryRights]::ReadKey, `$inh, `$prop, `$allow)))
        `$acl.AddAccessRule((New-Object System.Security.AccessControl.RegistryAccessRule('BUILTIN\Administrators', ([System.Security.AccessControl.RegistryRights]::ReadKey -bor [System.Security.AccessControl.RegistryRights]::ChangePermissions), `$inh, `$prop, `$allow)))
        `$rk.SetAccessControl(`$acl); `$rk.Close(); `$log.Add("Service [OK] Disabled & ACL terkunci: `$s")
    } catch { `$log.Add("Service [WARN] `$s : " + `$_.Exception.Message) }
}
`$tCount = 0
foreach (`$tp in `$taskPaths) { Get-ScheduledTask -TaskPath `$tp -ErrorAction SilentlyContinue | ForEach-Object { try { Disable-ScheduledTask -TaskPath `$_.TaskPath -TaskName `$_.TaskName -ErrorAction Stop | Out-Null; `$tCount++ } catch {} } }
`$log.Add("Scheduled Tasks OS Update dinonaktifkan (via SYSTEM): `$tCount task.")
"@
        foreach ($line in (Invoke-AsSystem $sysBlockScript)) { Write-UiLog "  $line" }

        # Layer 3: Fake WSUS + Official ADMX Update Class Routing (OS=WSUS blocked, Other/Store=Internet allowed)
        $wuPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; $auPol = "$wuPol\AU"
        Ensure-RegKey $wuPol; Ensure-RegKey $auPol
        Remove-ItemProperty -Path $wuPol -Name 'DoNotConnectToWindowsUpdateInternetLocations','DisableWindowsUpdateAccess','DisableDualScan','SetDisableUXWUAccess' -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $wuPol -Name 'WUServer'                                   -Value 'http://127.0.0.1' -Type String -Force
        Set-ItemProperty -Path $wuPol -Name 'WUStatusServer'                             -Value 'http://127.0.0.1' -Type String -Force
        Set-ItemProperty -Path $wuPol -Name 'UpdateServiceUrlAlternate'                  -Value 'http://127.0.0.1' -Type String -Force
        Set-ItemProperty -Path $wuPol -Name 'DisableOSUpgrade'                           -Value 1 -Type DWord -Force
        Set-ItemProperty -Path $wuPol -Name 'ExcludeWUDriversInQualityUpdate'            -Value 1 -Type DWord -Force
        Set-ItemProperty -Path $wuPol -Name 'SetPolicyDrivenUpdateSourceForFeatureUpdates' -Value 1 -Type DWord -Force
        Set-ItemProperty -Path $wuPol -Name 'SetPolicyDrivenUpdateSourceForQualityUpdates' -Value 1 -Type DWord -Force
        Set-ItemProperty -Path $wuPol -Name 'SetPolicyDrivenUpdateSourceForDriverUpdates'  -Value 1 -Type DWord -Force
        Set-ItemProperty -Path $wuPol -Name 'SetPolicyDrivenUpdateSourceForOtherUpdates'   -Value 0 -Type DWord -Force
        Set-ItemProperty -Path $auPol -Name 'UseWUServer'                                -Value 1 -Type DWord -Force
        Set-ItemProperty -Path $auPol -Name 'UseUpdateClassPolicySource'                 -Value 1 -Type DWord -Force
        Set-ItemProperty -Path $auPol -Name 'NoAutoUpdate'                               -Value 1 -Type DWord -Force
        Set-ItemProperty -Path $auPol -Name 'NoAutoRebootWithLoggedOnUsers'              -Value 1 -Type DWord -Force
        Set-ItemProperty -Path $auPol -Name 'NoAUShutdownOption'                         -Value 1 -Type DWord -Force

        # Layer 4: Pause OS Update 20 Tahun (proteksi tambahan termasuk Windows Home)
        [void](Set-Pause20YCore)

        # Layer 5: IFEO Trap khusus nag/medic OS Update (TIDAK menyentuh UsoClient/MoUsoCoreWorker)
        foreach ($exe in $script:HardIfeoTargets) { $ip = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\$exe"; Ensure-RegKey $ip; Set-ItemProperty -Path $ip -Name 'Debugger' -Value 'systray.exe' -Type String -Force }

        # Jamin jalur Microsoft Store sehat (wuauserv/DoSvc/BITS/InstallService bebas kunci & aktif)
        Ensure-StoreDownloadPipeline -UsoStart 'demand' -KeepWsusClassRouting -RestartQueue
        Write-UiLog "=== HARD BLOCK (STORE-SAFE) SELESAI! Windows OS Update terkunci, Microsoft Store tetap bisa download normal. ==="
    } catch { Write-UiLog "ERROR Hard Block: $($_.Exception.Message)" }
    finally { Refresh-AllStatus; Set-AllButtonsEnabled $true }
})

$btnHardUnblock.Add_Click({
    Set-AllButtonsEnabled $false
    try { Write-UiLog "=== MEMULAI UNBLOCK ==="; Invoke-HardUnblockCore; Write-UiLog "=== UNBLOCK SELESAI! ===" }
    catch { Write-UiLog "ERROR Unblock: $($_.Exception.Message)" }
    finally { Refresh-AllStatus; Set-AllButtonsEnabled $true }
})

$btnDisableDriver.Add_Click({
    Set-AllButtonsEnabled $false
    try {
        $wuPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; $drvPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DriverSearching'
        $drvCur = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DriverSearching'; $meta = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Device Metadata'
        Ensure-RegKey $wuPol; Ensure-RegKey $drvPol; Ensure-RegKey $drvCur; Ensure-RegKey $meta
        Set-ItemProperty -Path $wuPol  -Name 'ExcludeWUDriversInQualityUpdate'   -Value 1 -Type DWord -Force
        Set-ItemProperty -Path $drvPol -Name 'DriverUpdateWizardWuSearchEnabled' -Value 0 -Type DWord -Force
        Set-ItemProperty -Path $drvCur -Name 'SearchOrderConfig'                 -Value 0 -Type DWord -Force
        Set-ItemProperty -Path $meta   -Name 'PreventDeviceMetadataFromNetwork'  -Value 1 -Type DWord -Force
        Write-UiLog "BERHASIL: Update driver via Windows Update diblokir."
    } catch { Write-UiLog "ERROR Disable Driver: $($_.Exception.Message)" }
    finally { Refresh-AllStatus; Set-AllButtonsEnabled $true }
})

$btnEnableDriver.Add_Click({
    Set-AllButtonsEnabled $false
    try {
        $wuPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; $drvPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DriverSearching'
        $metaPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Device Metadata'; $drvCur = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DriverSearching'; $meta = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Device Metadata'
        if (Test-Path $wuPol)   { Remove-ItemProperty -Path $wuPol   -Name 'ExcludeWUDriversInQualityUpdate' -ErrorAction SilentlyContinue; Remove-EmptyRegKey $wuPol }
        if (Test-Path $drvPol)  { Remove-ItemProperty -Path $drvPol  -Name 'DontPromptForWindowsUpdate','DontSearchWindowsUpdate','DriverUpdateWizardWuSearchEnabled' -ErrorAction SilentlyContinue; Remove-EmptyRegKey $drvPol }
        if (Test-Path $metaPol) { Remove-ItemProperty -Path $metaPol -Name 'PreventDeviceMetadataFromNetwork' -ErrorAction SilentlyContinue; Remove-EmptyRegKey $metaPol }
        if (Test-Path $drvCur)  { Set-ItemProperty -Path $drvCur -Name 'SearchOrderConfig' -Value 1 -Type DWord -Force; Remove-ItemProperty -Path $drvCur -Name 'DontSearchWindowsUpdate' -ErrorAction SilentlyContinue }
        if (Test-Path $meta)    { Remove-ItemProperty -Path $meta -Name 'PreventDeviceMetadataFromNetwork' -ErrorAction SilentlyContinue }
        Write-UiLog "BERHASIL: Update driver via Windows Update dikembalikan ke default Windows."
    } catch { Write-UiLog "ERROR Enable Driver: $($_.Exception.Message)" }
    finally { Refresh-AllStatus; Set-AllButtonsEnabled $true }
})

$btnTargetLock.Add_Click({
    Set-AllButtonsEnabled $false
    try {
        $ver = $targetVerBox.Text.Trim().ToUpper()
        if ($ver -notmatch '^[0-9]{2}H[0-9]$') { Write-UiLog "ERROR: Format versi tidak valid ('$ver'). Wajib 2 angka + H + 1 angka (contoh: 24H2, 25H2)."; return }
        $wuPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; Ensure-RegKey $wuPol
        Set-ItemProperty -Path $wuPol -Name 'TargetReleaseVersion'     -Value 1                 -Type DWord  -Force
        Set-ItemProperty -Path $wuPol -Name 'ProductVersion'           -Value $script:OsProduct -Type String -Force
        Set-ItemProperty -Path $wuPol -Name 'TargetReleaseVersionInfo' -Value $ver              -Type String -Force
        Write-UiLog "BERHASIL: Versi dikunci ke '$($script:OsProduct) $ver'."
        if ($ver -notmatch '^[0-9]{2}H[12]$') { Write-UiLog "Catatan: Rilis resmi Windows umumnya memakai akhiran H1 atau H2." }
        if ($script:OsEdition -match 'Home|Core') { Write-UiLog "Catatan: Edisi Home umumnya mengabaikan policy TargetReleaseVersion." }
    } catch { Write-UiLog "ERROR Target Lock: $($_.Exception.Message)" }
    finally { Refresh-AllStatus; Set-AllButtonsEnabled $true }
})

$btnTargetReset.Add_Click({
    Set-AllButtonsEnabled $false
    try {
        $wuPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
        if (Test-Path $wuPol) { Remove-ItemProperty -Path $wuPol -Name 'TargetReleaseVersion','ProductVersion','TargetReleaseVersionInfo' -ErrorAction SilentlyContinue; Remove-EmptyRegKey $wuPol }
        Write-UiLog "BERHASIL: Kunci Target Release dihapus."
    } catch { Write-UiLog "ERROR Target Reset: $($_.Exception.Message)" }
    finally { Refresh-AllStatus; Set-AllButtonsEnabled $true }
})

$btnFactoryReset.Add_Click({
    $deep = [bool]$chkDeepPolicy.IsChecked
    $extraMsg = if ($deep) { "`n- Hapus Policy Telemetry (DataCollection) & reset Local GPO (Registry.pol - backup otomatis)." } else { "`n- Policy Telemetry & Local GPO TIDAK disentuh." }
    if ([System.Windows.MessageBox]::Show("FACTORY RESET TOTAL akan mengembalikan seluruh pengaturan Windows Update ke bawaan asli Windows:$extraMsg`n`nLanjutkan?", "Konfirmasi Factory Reset Total", 'YesNo', 'Question') -ne 'Yes') { return }
    Set-AllButtonsEnabled $false
    try {
        Write-UiLog "=== MEMULAI FACTORY RESET TOTAL ==="
        Invoke-HardUnblockCore
        foreach ($polKey in @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate','HKCU:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate','HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization','HKLM:\SOFTWARE\Policies\Microsoft\Windows\DriverSearching','HKLM:\SOFTWARE\Policies\Microsoft\Windows\Device Metadata')) {
            if (Test-Path -LiteralPath $polKey) { Remove-Item -LiteralPath $polKey -Recurse -Force -ErrorAction SilentlyContinue; Write-UiLog "Dihapus total: $polKey" }
        }
        $doCfg = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DeliveryOptimization\Config'
        if (Test-Path -LiteralPath $doCfg) { Remove-ItemProperty -Path $doCfg -Name 'DODownloadMode' -ErrorAction SilentlyContinue }
        $expPol = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'
        if ((Get-ItemProperty -Path $expPol -Name 'SettingsPageVisibility' -ErrorAction SilentlyContinue).SettingsPageVisibility -eq 'hide:windowsupdate') { Remove-ItemProperty -Path $expPol -Name 'SettingsPageVisibility' -ErrorAction SilentlyContinue }
        foreach ($storePol in @('HKLM:\SOFTWARE\Policies\Microsoft\WindowsStore','HKCU:\SOFTWARE\Policies\Microsoft\WindowsStore')) {
            if (Test-Path -LiteralPath $storePol) {
                Remove-ItemProperty -Path $storePol -Name 'AutoDownload','RemoveWindowsStore','DisableStoreApps' -ErrorAction SilentlyContinue
                Remove-EmptyRegKey $storePol
            }
        }
        Clear-PauseSettingsCore
        $uxPath = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'
        if (Test-Path $uxPath) { Remove-ItemProperty -Path $uxPath -Name 'ExcludeWUDriversInQualityUpdate','BranchReadinessLevel','DeferFeatureUpdatesPeriodInDays','DeferQualityUpdatesPeriodInDays' -ErrorAction SilentlyContinue }
        $drvCur = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DriverSearching'
        if (Test-Path $drvCur) { Set-ItemProperty -Path $drvCur -Name 'SearchOrderConfig' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue; Remove-ItemProperty -Path $drvCur -Name 'DontSearchWindowsUpdate' -ErrorAction SilentlyContinue }
        $meta = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Device Metadata'
        if (Test-Path $meta) { Remove-ItemProperty -Path $meta -Name 'PreventDeviceMetadataFromNetwork' -ErrorAction SilentlyContinue }

        $sysCleanPolicies = @'
Stop-Service -Name 'UsoSvc' -Force -ErrorAction SilentlyContinue
Stop-Service -Name 'wuauserv' -Force -ErrorAction SilentlyContinue
$psKey = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\PolicyState'
if (Test-Path -LiteralPath $psKey) { Remove-Item -LiteralPath $psKey -Recurse -Force -ErrorAction SilentlyContinue; $log.Add("Cache UpdatePolicy\PolicyState dibersihkan.") }
$pmCur = 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Update'
if (Test-Path -LiteralPath $pmCur) { Remove-ItemProperty -Path $pmCur -Name 'ExcludeWUDriversInQualityUpdate','DisableOSUpgrade','DisableUpdateService' -ErrorAction SilentlyContinue }
$pmDef = 'HKLM:\SOFTWARE\Microsoft\PolicyManager\default\Update'
if (Test-Path -LiteralPath $pmDef) { Remove-ItemProperty -Path $pmDef -Name 'ExcludeWUDriversInQualityUpdate' -ErrorAction SilentlyContinue }
'@
        foreach ($line in (Invoke-AsSystem $sysCleanPolicies)) { Write-UiLog "  $line" }

        if ($deep) {
            foreach ($dcKey in @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection','HKCU:\SOFTWARE\Policies\Microsoft\Windows\DataCollection','HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection')) {
                if (Test-Path -LiteralPath $dcKey) { Remove-Item -LiteralPath $dcKey -Recurse -Force -ErrorAction SilentlyContinue; Write-UiLog "Dihapus: $dcKey" }
            }
            $ts = Get-Date -Format 'yyyyMMdd_HHmmss'; $gpoBkDir = Join-Path $script:BackupDir "gpo_backup_$ts"
            foreach ($polFile in @("$env:WINDIR\System32\GroupPolicy\Machine\Registry.pol","$env:WINDIR\System32\GroupPolicy\User\Registry.pol")) {
                if (Test-Path -LiteralPath $polFile) {
                    if (-not (Test-Path $gpoBkDir)) { New-Item -Path $gpoBkDir -ItemType Directory -Force | Out-Null }
                    $scope = Split-Path (Split-Path $polFile -Parent) -Leaf
                    Copy-Item -LiteralPath $polFile -Destination (Join-Path $gpoBkDir "${scope}_Registry.pol") -Force -ErrorAction SilentlyContinue
                    Remove-Item -LiteralPath $polFile -Force -ErrorAction SilentlyContinue
                    Write-UiLog "Local GPO dihapus (backup: $gpoBkDir): $scope\Registry.pol"
                }
            }
        }
        Ensure-StoreDownloadPipeline -UsoStart 'auto' -RestartQueue -StartWu
        if (Test-Path "$env:WINDIR\System32\UsoClient.exe") { Start-Process -FilePath "$env:WINDIR\System32\UsoClient.exe" -ArgumentList 'RefreshSettings' -WindowStyle Hidden -ErrorAction SilentlyContinue }
        Write-UiLog "=== FACTORY RESET SELESAI! ==="
    } catch { Write-UiLog "ERROR Factory Reset: $($_.Exception.Message)" }
    finally { Refresh-AllStatus -LogOrgSources; Set-AllButtonsEnabled $true }
})

# ============================================================================
# AKSI TAB 2: CLEANING (1-KLIK DEEP CLEAN OTOMATIS)
# ============================================================================
$btnStartClean.Add_Click({
    Set-PillBadge $cleanPill $cleanBadge "Running..." '#EFF6FF' '#2563EB'
    Set-StepVisual 1 $false
    $cleanProgressBar.Value = 4; $cleanPctText.Text = "4%"; $cleanStepText.Text = "Memulai Windows Deep Cleaner..."
    $statFreedVal.Text = "Cleaning..."; $statFreedVal.Foreground = $script:BrushConv.ConvertFromString('#2563EB'); $statFreedSub.Text = "Mohon tunggu hingga selesai"
    Write-UiLog "=== MEMULAI WINDOWS DEEP CLEANER (7 TAHAP OTOMATIS) ==="

    $cleanWorker = {
        param($State)
        $ErrorActionPreference = 'Continue'
        function Add-WLog([string]$M) { $State.Logs.Enqueue($M) }
        function Clear-DirSafe([string]$DirPath) {
            if ([string]::IsNullOrWhiteSpace($DirPath) -or (-not (Test-Path -LiteralPath $DirPath))) { return }
            Get-ChildItem -LiteralPath $DirPath -Force -ErrorAction SilentlyContinue | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
        }
        function Measure-Space {
            $sysRoot = ($env:SystemDrive + '\')
            $drives  = [System.IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' }
            $sysDrv  = $drives | Where-Object { $_.Name -ieq $sysRoot } | Select-Object -First 1
            $cVal    = if ($sysDrv) { [double]$sysDrv.AvailableFreeSpace } else { 0.0 }
            $allVal  = [double](($drives | Measure-Object -Property AvailableFreeSpace -Sum).Sum)
            return @($cVal, $allVal)
        }
        $restarted = New-Object System.Collections.Generic.List[string]
        try {
            $before = Measure-Space; $State.CBefore = $before[0]; $State.AllBefore = $before[1]
            Add-WLog ("Free Space awal ({0}): {1:N2} GB" -f $env:SystemDrive, ($before[0] / 1GB))

            $State.Step = 1; $State.Pct = 10; $State.StatusTxt = "[1/7] Menghentikan sementara service Windows Update..."
            Add-WLog $State.StatusTxt
            foreach ($s in @('wuauserv','bits','dosvc')) {
                $svc = Get-Service -Name $s -ErrorAction SilentlyContinue
                if ($svc -and $svc.Status -eq 'Running') { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue; $restarted.Add($s) }
            }
            $State.Step = 2; $State.Pct = 22; $State.StatusTxt = "[2/7] Membersihkan file Temp sistem & pengguna..."
            Add-WLog $State.StatusTxt; Clear-DirSafe $env:TEMP; Clear-DirSafe (Join-Path $env:WINDIR 'Temp')

            $State.Step = 3; $State.Pct = 36; $State.StatusTxt = "[3/7] Membersihkan cache Windows Update & Delivery Optimization..."
            Add-WLog $State.StatusTxt
            Clear-DirSafe (Join-Path $env:WINDIR 'SoftwareDistribution\Download')
            Clear-DirSafe (Join-Path $env:WINDIR 'SoftwareDistribution\DeliveryOptimization')
            try { Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue | Out-Null } catch {}

            $State.Step = 4; $State.Pct = 52; $State.StatusTxt = "[4/7] Membersihkan Crash Dumps, WER, Logs & UWP TempState..."
            Add-WLog $State.StatusTxt
            foreach ($d in @((Join-Path $env:LOCALAPPDATA 'CrashDumps'),(Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportArchive'),(Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportQueue'),(Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\WER'),(Join-Path $env:WINDIR 'Minidump'),(Join-Path $env:WINDIR 'Logs\CBS'),(Join-Path $env:WINDIR 'Logs\DISM'),(Join-Path $env:WINDIR 'Logs\WindowsUpdate'))) { Clear-DirSafe $d }
            foreach ($f in @('MEMORY.DMP','setupact.log','setuperr.log')) { $fp = Join-Path $env:WINDIR $f; if (Test-Path -LiteralPath $fp) { Remove-Item -LiteralPath $fp -Force -ErrorAction SilentlyContinue } }
            $pkgRoot = Join-Path $env:LOCALAPPDATA 'Packages'
            if (Test-Path -LiteralPath $pkgRoot) { Get-ChildItem -LiteralPath $pkgRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object { $ts = Join-Path $_.FullName 'TempState'; if (Test-Path -LiteralPath $ts) { Clear-DirSafe $ts } } }
            foreach ($s in $restarted) { Start-Service -Name $s -ErrorAction SilentlyContinue }; $restarted.Clear()

            $State.Step = 5; $State.Pct = 66; $State.StatusTxt = "[5/7] Mengosongkan Recycle Bin & flush DNS cache..."
            Add-WLog $State.StatusTxt
            try { Clear-RecycleBin -Force -ErrorAction SilentlyContinue } catch {}
            Start-Process -FilePath 'ipconfig.exe' -ArgumentList '/flushdns' -Wait -WindowStyle Hidden -ErrorAction SilentlyContinue

            $State.Step = 6; $State.Pct = 78; $State.StatusTxt = "[6/7] Menjalankan Windows Disk Cleanup (cleanmgr)..."
            Add-WLog $State.StatusTxt
            $vcKeys = @('Delivery Optimization Files','Device Driver Packages','Old ChkDsk Files','Previous Installations','Recycle Bin','Setup Log Files','System error memory dump files','System error minidump files','Temporary Files','Temporary Setup Files','Update Cleanup','Upgrade Discarded Files','Windows Error Reporting Files','Windows Upgrade Log Files')
            $vcBase = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'
            foreach ($k in $vcKeys) { $p = Join-Path $vcBase $k; if (Test-Path -LiteralPath $p) { Set-ItemProperty -Path $p -Name 'StateFlags1337' -Value 2 -Type DWord -Force -ErrorAction SilentlyContinue } }
            Start-Process -FilePath 'cleanmgr.exe' -ArgumentList '/sagerun:1337' -Wait -WindowStyle Hidden -ErrorAction SilentlyContinue

            $State.Step = 7; $State.Pct = 90; $State.StatusTxt = "[7/7] Membersihkan Component Store (WinSxS) via DISM..."
            Add-WLog $State.StatusTxt
            Start-Process -FilePath 'Dism.exe' -ArgumentList '/Online /Cleanup-Image /StartComponentCleanup' -Wait -WindowStyle Hidden -ErrorAction SilentlyContinue

            $after = Measure-Space; $State.CAfter = $after[0]; $State.AllAfter = $after[1]
            $State.Pct = 100; $State.StatusTxt = "Pembersihan selesai!"
        } catch { $State.ErrorMsg = $_.Exception.Message }
        finally { foreach ($s in $restarted) { Start-Service -Name $s -ErrorAction SilentlyContinue }; $State.Done = $true }
    }

    Start-BackgroundJob -JobTitle 'Windows Deep Cleaner' -WorkerScript $cleanWorker -InitialState @{ Step=1; Pct=4; StatusTxt='[1/7] Memulai...'; SysDrive=$env:SystemDrive; CBefore=0.0; CAfter=0.0; AllBefore=0.0; AllAfter=0.0 } -OnTick {
        param($st)
        $cleanProgressBar.Value = $st.Pct; $cleanPctText.Text = "$($st.Pct)%"; $cleanStepText.Text = $st.StatusTxt
        if (-not $st.Done) { Set-StepVisual $st.Step $false; Set-PillBadge $cleanPill $cleanBadge "Step $($st.Step)/7" '#EFF6FF' '#2563EB' }
    } -OnComplete {
        param($st)
        Refresh-DiskStatsUI
        if ($st.ErrorMsg) { Set-PillBadge $cleanPill $cleanBadge "Error" '#FEF2F2' '#DC2626'; $statFreedVal.Text = "Error"; $statFreedVal.Foreground = $script:BrushConv.ConvertFromString('#DC2626'); Write-UiLog "ERROR Deep Clean: $($st.ErrorMsg)" }
        else {
            Set-StepVisual 7 $true; Set-PillBadge $cleanPill $cleanBadge "Completed" '#ECFDF5' '#059669'
            $cDiff = [Math]::Max(0.0, ($st.CAfter - $st.CBefore)); $allDiff = [Math]::Max(0.0, ($st.AllAfter - $st.AllBefore))
            $statFreedVal.Text = "+$(Format-BytesHuman $cDiff)"; $statFreedVal.Foreground = $script:BrushConv.ConvertFromString('#059669')
            $statFreedSub.Text = ("All drives: +{0:N1} MB" -f ($allDiff / 1MB))
            Write-UiLog ("=== PEMBERSIHAN SELESAI === Dibebaskan ({0}): {1:N2} MB ({2:N2} GB) | Semua Drive: {3:N2} MB" -f $st.SysDrive, ($cDiff/1MB), ($cDiff/1GB), ($allDiff/1MB))
        }
    }
})

# ============================================================================
# AKSI TAB 3: REPAIR
# ============================================================================
$btnCreateRP.Add_Click({
    Set-PillBadge $rpPill $rpBadge "Creating..." '#EFF6FF' '#2563EB'
    Write-UiLog "=== MEMBUAT SYSTEM RESTORE POINT ==="
    $worker = {
        param($State)
        try {
            Set-Service -Name 'VSS' -StartupType Manual -ErrorAction SilentlyContinue
            Enable-ComputerRestore -Drive "$($env:SystemDrive)\" -ErrorAction SilentlyContinue
            $srKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
            if (Test-Path $srKey) { Set-ItemProperty -Path $srKey -Name 'SystemRestorePointCreationFrequency' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue }
            $desc = "WindowsControl Backup $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
            $State.Logs.Enqueue("Membuat checkpoint: '$desc'...")
            Checkpoint-Computer -Description $desc -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
            $State.Logs.Enqueue("BERHASIL: Restore Point '$desc' telah dibuat.")
        } catch { $State.ErrorMsg = $_.Exception.Message } finally { $State.Done = $true }
    }
    Start-BackgroundJob -JobTitle 'Restore Point' -WorkerScript $worker -InitialState @{} -OnTick $null -OnComplete {
        param($st)
        if ($st.ErrorMsg) { Set-PillBadge $rpPill $rpBadge "Failed" '#FEF2F2' '#DC2626'; Write-UiLog "ERROR Restore Point: $($st.ErrorMsg)" }
        else { Set-PillBadge $rpPill $rpBadge "Created" '#ECFDF5' '#059669' }
    }
})

$btnSysHealth.Add_Click({
    if ([System.Windows.MessageBox]::Show("Menjalankan DISM /RestoreHealth diikuti SFC /scannow membutuhkan 3-10 menit di background.`n`nLanjutkan?", "Konfirmasi System Health Repair", 'YesNo', 'Question') -ne 'Yes') { return }
    Set-PillBadge $healthPill $healthBadge "Running..." '#EFF6FF' '#2563EB'
    Write-UiLog "=== MEMULAI SYSTEM HEALTH REPAIR (DISM + SFC) ==="
    $worker = {
        param($State)
        try {
            $State.Logs.Enqueue("[1/2] Menjalankan DISM /Online /Cleanup-Image /RestoreHealth...")
            $p1 = Start-Process -FilePath 'Dism.exe' -ArgumentList '/Online /Cleanup-Image /RestoreHealth' -Wait -PassThru -WindowStyle Hidden
            $State.Logs.Enqueue("DISM selesai (exit code: $($p1.ExitCode)).")
            $State.Logs.Enqueue("[2/2] Menjalankan SFC /scannow...")
            $p2 = Start-Process -FilePath 'sfc.exe' -ArgumentList '/scannow' -Wait -PassThru -WindowStyle Hidden
            $State.Logs.Enqueue("SFC selesai (exit code: $($p2.ExitCode)).")
            $State.Logs.Enqueue("=== SYSTEM HEALTH REPAIR SELESAI! ===")
        } catch { $State.ErrorMsg = $_.Exception.Message } finally { $State.Done = $true }
    }
    Start-BackgroundJob -JobTitle 'System Health Repair' -WorkerScript $worker -InitialState @{} -OnTick $null -OnComplete {
        param($st)
        if ($st.ErrorMsg) { Set-PillBadge $healthPill $healthBadge "Error" '#FEF2F2' '#DC2626'; Write-UiLog "ERROR Health Repair: $($st.ErrorMsg)" }
        else { Set-PillBadge $healthPill $healthBadge "Completed" '#ECFDF5' '#059669' }
    }
})

$btnNetReset.Add_Click({
    Set-AllButtonsEnabled $false
    try {
        Set-PillBadge $netPill $netBadge "Resetting..." '#EFF6FF' '#2563EB'
        Write-UiLog "=== MEMULAI NETWORK STACK RESET ==="
        Start-Process -FilePath 'ipconfig.exe' -ArgumentList '/flushdns' -Wait -WindowStyle Hidden -ErrorAction SilentlyContinue
        Start-Process -FilePath 'netsh.exe'    -ArgumentList 'winsock reset' -Wait -WindowStyle Hidden -ErrorAction SilentlyContinue
        Start-Process -FilePath 'netsh.exe'    -ArgumentList 'int ip reset' -Wait -WindowStyle Hidden -ErrorAction SilentlyContinue
        Set-PillBadge $netPill $netBadge "Done" '#ECFDF5' '#059669'
        Write-UiLog "BERHASIL: DNS di-flush, Winsock & TCP/IP di-reset. Restart PC agar efek penuh berlaku."
    } catch { Set-PillBadge $netPill $netBadge "Error" '#FEF2F2' '#DC2626'; Write-UiLog "ERROR Network Reset: $($_.Exception.Message)" }
    finally { Set-AllButtonsEnabled $true }
})

$btnStoreRepair.Add_Click({
    Set-PillBadge $storePill $storeBadge "Repairing..." '#EFF6FF' '#2563EB'
    Write-UiLog "=== MEMULAI MICROSOFT STORE REPAIR (FULL DOWNLOAD PIPELINE) ==="
    $worker = {
        param($State)
        $ErrorActionPreference = 'Continue'
        try {
            # 1. Buka blokir policy WU/Store pembuat download macet/muter-muter (tetap hormati Hard Block Store-Safe)
            $State.Logs.Enqueue("[1/5] Memeriksa & membersihkan policy penghambat Microsoft Store...")
            $wuPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
            $auPol = "$wuPol\AU"
            if (Test-Path -LiteralPath $wuPol) {
                Remove-ItemProperty -Path $wuPol -Name 'DoNotConnectToWindowsUpdateInternetLocations','DisableWindowsUpdateAccess','DisableDualScan','SetDisableUXWUAccess' -ErrorAction SilentlyContinue
                $useWs = (Get-ItemProperty -Path $auPol -Name 'UseWUServer' -ErrorAction SilentlyContinue).UseWUServer
                if ($useWs -eq 1) {
                    if (-not (Test-Path -LiteralPath $auPol)) { New-Item -Path $auPol -Force | Out-Null }
                    Set-ItemProperty -Path $auPol -Name 'UseUpdateClassPolicySource'                 -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
                    Set-ItemProperty -Path $wuPol -Name 'SetPolicyDrivenUpdateSourceForOtherUpdates' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
                    $State.Logs.Enqueue("  Hard Block terdeteksi: rute Store (OtherUpdates=0) diaktifkan agar Store tetap bisa download.")
                }
            }
            $cuWuPol = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\WindowsUpdate'
            if (Test-Path -LiteralPath $cuWuPol) { Remove-ItemProperty -Path $cuWuPol -Name 'DisableWindowsUpdateAccess' -ErrorAction SilentlyContinue }
            foreach ($sp in @('HKLM:\SOFTWARE\Policies\Microsoft\WindowsStore','HKCU:\SOFTWARE\Policies\Microsoft\WindowsStore')) {
                if (Test-Path -LiteralPath $sp) { Remove-ItemProperty -Path $sp -Name 'RemoveWindowsStore','DisableStoreApps' -ErrorAction SilentlyContinue }
            }
            foreach ($exe in @('UsoClient.exe','MoUsoCoreWorker.exe')) {
                $ip = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\$exe"
                if (Test-Path -LiteralPath $ip) { Remove-ItemProperty -Path $ip -Name 'Debugger' -ErrorAction SilentlyContinue }
            }

            # 2. Buka ACL terkunci (jika sisa Hard Block lama) & pulihkan service wajib Store via SYSTEM
            $State.Logs.Enqueue("[2/5] Memulihkan service wajib Store (wuauserv, DoSvc, BITS, InstallService, ClipSVC)...")
            foreach ($s in @('wuauserv','UsoSvc','DoSvc','BITS','InstallService','ClipSVC','CryptSvc','LicenseManager')) {
                try {
                    $curAcl = Get-Acl -Path "HKLM:\SYSTEM\CurrentControlSet\Services\$s" -ErrorAction SilentlyContinue
                    if ($curAcl -and $curAcl.AreAccessRulesProtected) {
                        $rk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Services\$s", [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [System.Security.AccessControl.RegistryRights]::ChangePermissions)
                        if ($rk) {
                            $acl = New-Object System.Security.AccessControl.RegistrySecurity
                            $acl.SetSecurityDescriptorSddlForm('D:AI(A;CI;KA;;;SY)(A;CI;KA;;;BA)(A;CI;KR;;;BU)(A;CI;KR;;;AC)', [System.Security.AccessControl.AccessControlSections]::Access)
                            $acl.SetAccessRuleProtection($false, $false)
                            $rk.SetAccessControl($acl); $rk.Close()
                        }
                    }
                } catch {}
            }

            $id       = [Guid]::NewGuid().ToString('N').Substring(0, 8)
            $tmpPs1   = Join-Path $env:TEMP "wctl_store_$id.ps1"
            $taskName = "WCTL_StoreFix_$id"
            $sysBody  = @'
$ErrorActionPreference = 'Continue'
$svcCfg = @(
    @{ Name='wuauserv';       Reg=3; Sc='demand' },
    @{ Name='DoSvc';          Reg=3; Sc='demand' },
    @{ Name='BITS';           Reg=3; Sc='demand' },
    @{ Name='UsoSvc';         Reg=3; Sc='demand' },
    @{ Name='InstallService'; Reg=3; Sc='demand' },
    @{ Name='ClipSVC';        Reg=3; Sc='demand' },
    @{ Name='CryptSvc';       Reg=2; Sc='auto'   },
    @{ Name='LicenseManager'; Reg=3; Sc='demand' }
)
foreach ($it in $svcCfg) {
    $p = "HKLM:\SYSTEM\CurrentControlSet\Services\$($it.Name)"
    if (-not (Test-Path -LiteralPath $p)) { continue }
    $cur = (Get-ItemProperty -Path $p -Name 'Start' -ErrorAction SilentlyContinue).Start
    if ($cur -eq 4 -or ($it.Name -eq 'CryptSvc' -and $cur -ne 2)) {
        Set-ItemProperty -Path $p -Name 'Start' -Value $it.Reg -Type DWord -Force -ErrorAction SilentlyContinue
        & sc.exe config $it.Name 'start=' $it.Sc 2>&1 | Out-Null
    }
}
foreach ($rs in @('InstallService','DoSvc','wuauserv','BITS')) { Stop-Service -Name $rs -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 600
$psKey = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\PolicyState'
if (Test-Path -LiteralPath $psKey) { Remove-Item -LiteralPath $psKey -Recurse -Force -ErrorAction SilentlyContinue }
try { Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue | Out-Null } catch {}
$doDir = Join-Path $env:WINDIR 'SoftwareDistribution\DeliveryOptimization'
if (Test-Path -LiteralPath $doDir) { Get-ChildItem -LiteralPath $doDir -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue }
Get-ScheduledTask -TaskPath '\Microsoft\Windows\InstallService\' -ErrorAction SilentlyContinue | ForEach-Object {
    if ($_.State -eq 'Disabled') { try { Enable-ScheduledTask -TaskPath $_.TaskPath -TaskName $_.TaskName -ErrorAction SilentlyContinue | Out-Null } catch {} }
}
foreach ($ss in @('CryptSvc','BITS','DoSvc','wuauserv','InstallService')) { Start-Service -Name $ss -ErrorAction SilentlyContinue }
'@
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($tmpPs1, $sysBody, $utf8NoBom)
            try {
                $tr = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$tmpPs1`""
                & schtasks.exe /Create /TN $taskName /TR $tr /SC ONCE /ST 00:00 /RU "NT AUTHORITY\SYSTEM" /RL HIGHEST /F 2>&1 | Out-Null
                & schtasks.exe /Run /TN $taskName 2>&1 | Out-Null
                $deadline = (Get-Date).AddSeconds(25)
                Start-Sleep -Milliseconds 400
                while ((Get-Date) -lt $deadline) {
                    $t = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
                    if (-not $t -or $t.State -ne 'Running') { break }
                    Start-Sleep -Milliseconds 250
                }
            } finally {
                & schtasks.exe /Delete /TN $taskName /F 2>&1 | Out-Null
                Remove-Item -LiteralPath $tmpPs1 -Force -ErrorAction SilentlyContinue
            }

            $State.Logs.Enqueue("[3/5] Menyegarkan Group Policy & cache Delivery Optimization...")
            Start-Process -FilePath 'gpupdate.exe' -ArgumentList '/force' -Wait -WindowStyle Hidden -ErrorAction SilentlyContinue

            $State.Logs.Enqueue("[4/5] Membersihkan cache Microsoft Store (WSReset)...")
            Stop-Process -Name 'WinStore.App' -Force -ErrorAction SilentlyContinue
            Start-Process -FilePath 'WSReset.exe' -WindowStyle Hidden -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 3
            Stop-Process -Name 'WinStore.App' -Force -ErrorAction SilentlyContinue

            $State.Logs.Enqueue("[5/5] Mendaftarkan ulang paket Microsoft Store & StorePurchaseApp...")
            $regCnt = 0
            foreach ($pkgName in @('Microsoft.WindowsStore','Microsoft.StorePurchaseApp')) {
                $pkg = Get-AppxPackage -AllUsers $pkgName -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($pkg -and $pkg.InstallLocation) {
                    Add-AppxPackage -DisableDevelopmentMode -Register (Join-Path $pkg.InstallLocation 'AppXManifest.xml') -ErrorAction SilentlyContinue
                    $regCnt++
                }
            }
            if ($regCnt -gt 0) {
                $State.Logs.Enqueue("BERHASIL: Jalur download Store dipulihkan, DO/Store cache dibersihkan & $regCnt paket didaftarkan ulang.")
            } else {
                $State.Logs.Enqueue("Catatan: Service & policy Store dipulihkan, namun paket Microsoft.WindowsStore tidak ditemukan.")
            }
        } catch { $State.ErrorMsg = $_.Exception.Message } finally { $State.Done = $true }
    }
    Start-BackgroundJob -JobTitle 'Microsoft Store Repair' -WorkerScript $worker -InitialState @{} -OnTick $null -OnComplete {
        param($st)
        Refresh-AllStatus
        if ($st.ErrorMsg) { Set-PillBadge $storePill $storeBadge "Error" '#FEF2F2' '#DC2626'; Write-UiLog "ERROR Store Repair: $($st.ErrorMsg)" }
        else { Set-PillBadge $storePill $storeBadge "Done" '#ECFDF5' '#059669' }
    }
})

$btnIconCache.Add_Click({
    Set-AllButtonsEnabled $false
    try {
        Set-PillBadge $iconPill $iconBadge "Rebuilding..." '#EFF6FF' '#2563EB'
        Write-UiLog "=== REBUILD ICON & THUMBNAIL CACHE ==="
        & taskkill.exe /F /IM explorer.exe 2>&1 | Out-Null
        Start-Sleep -Milliseconds 700
        $expDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer'
        $delCnt = 0
        if (Test-Path $expDir) {
            Get-ChildItem -Path $expDir -Include 'iconcache*.db','thumbcache*.db' -Force -ErrorAction SilentlyContinue | ForEach-Object {
                Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
                if (-not (Test-Path -LiteralPath $_.FullName)) { $delCnt++ }
            }
        }
        $oldIc = Join-Path $env:LOCALAPPDATA 'IconCache.db'
        if (Test-Path $oldIc) { Remove-Item -LiteralPath $oldIc -Force -ErrorAction SilentlyContinue }
        Start-Process -FilePath 'explorer.exe'
        Set-PillBadge $iconPill $iconBadge "Rebuilt" '#ECFDF5' '#059669'
        Write-UiLog "BERHASIL: $delCnt file cache ikon/thumbnail dihapus dan Explorer dimulai ulang."
    } catch { Set-PillBadge $iconPill $iconBadge "Error" '#FEF2F2' '#DC2626'; Write-UiLog "ERROR Icon Cache: $($_.Exception.Message)" }
    finally { Set-AllButtonsEnabled $true }
})

$btnWuRepair.Add_Click({
    if (Test-IsHardBlocked) { Write-UiLog "PERINGATAN: Hard Block sedang aktif. Jalankan 'Unblock' di tab Updates dulu."; return }
    Set-PillBadge $wuFixPill $wuFixBadge "Fixing..." '#EFF6FF' '#2563EB'
    Write-UiLog "=== MEMULAI WINDOWS UPDATE COMPONENTS REPAIR ==="
    $worker = {
        param($State)
        try {
            $svcs = @('InstallService','DoSvc','UsoSvc','wuauserv','bits','cryptsvc')
            foreach ($s in $svcs) { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue }
            Start-Sleep -Milliseconds 600
            try { Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue | Out-Null } catch {}
            foreach ($dir in @((Join-Path $env:WINDIR 'SoftwareDistribution'),(Join-Path $env:WINDIR 'System32\catroot2'))) {
                if (Test-Path -LiteralPath $dir) { Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue; $State.Logs.Enqueue("Dibersihkan: $dir") }
            }
            Set-Service -Name 'wuauserv'       -StartupType Manual -ErrorAction SilentlyContinue
            Set-Service -Name 'bits'           -StartupType Manual -ErrorAction SilentlyContinue
            Set-Service -Name 'InstallService' -StartupType Manual -ErrorAction SilentlyContinue
            & sc.exe config DoSvc 'start=' demand 2>&1 | Out-Null
            Get-ScheduledTask -TaskPath '\Microsoft\Windows\InstallService\' -ErrorAction SilentlyContinue | ForEach-Object {
                if ($_.State -eq 'Disabled') { Enable-ScheduledTask -TaskPath $_.TaskPath -TaskName $_.TaskName -ErrorAction SilentlyContinue | Out-Null }
            }
            foreach ($s in @('cryptsvc','bits','DoSvc','wuauserv','UsoSvc','InstallService')) { Start-Service -Name $s -ErrorAction SilentlyContinue }
            $State.Logs.Enqueue("BERHASIL: Komponen Windows Update & Delivery Optimization di-reset serta service dijalankan kembali.")
        } catch { $State.ErrorMsg = $_.Exception.Message } finally { $State.Done = $true }
    }
    Start-BackgroundJob -JobTitle 'Windows Update Repair' -WorkerScript $worker -InitialState @{} -OnTick $null -OnComplete {
        param($st)
        if ($st.ErrorMsg) { Set-PillBadge $wuFixPill $wuFixBadge "Error" '#FEF2F2' '#DC2626'; Write-UiLog "ERROR WU Repair: $($st.ErrorMsg)" }
        else { Set-PillBadge $wuFixPill $wuFixBadge "Fixed" '#ECFDF5' '#059669' }
    }
})

# ============================================================================
# AKSI TAB 4: SECURITY (OPTIMIZE WINDOWS SECURITY - CPU & RAM LIGHT)
# ============================================================================
$btnSecOptAll.Add_Click({
    Set-AllButtonsEnabled $false
    try {
        $info = Get-DefenderRuntimeInfo
        Write-UiLog "============================================================"
        Write-UiLog "=== OPTIMIZE ALL WINDOWS SECURITY (SAFE - PROTEKSI TETAP AKTIF) ==="
        if ($info.ServiceRunning) {
            Write-UiLog ("Status Defender: Running | Real-Time={0} | TamperProtection={1}" -f $info.RealTimeOn, $info.TamperOn)
        } else {
            Write-UiLog "Catatan: Service WinDefend sedang tidak aktif / ditangani antivirus lain. Policy optimasi tetap disimpan."
        }
        Invoke-SecCpuThrottle
        Invoke-SecIdleSchedule
        Invoke-SecLightScan
        Invoke-SecTelemetry
        Invoke-SecTrimCache
        Write-UiLog "=== SELESAI! Windows Security tetap aktif melindungi PC dengan beban CPU & RAM jauh lebih ringan. ==="
    } catch { Write-UiLog "ERROR Optimize Security: $($_.Exception.Message)" }
    finally { Refresh-SecurityStatus; Set-AllButtonsEnabled $true }
})

$btnSecDefAll.Add_Click({
    if ([System.Windows.MessageBox]::Show("Kembalikan seluruh optimasi Windows Defender (CPU, Idle, Scan Scope, Telemetry) ke default Windows?", "Konfirmasi Restore Security", 'YesNo', 'Question') -ne 'Yes') { return }
    Set-AllButtonsEnabled $false
    try {
        Write-UiLog "=== RESTORE OPTIMASI WINDOWS SECURITY KE DEFAULT ==="
        Restore-SecCpuThrottle
        Restore-SecIdleSchedule
        Restore-SecLightScan
        Restore-SecTelemetry
        Write-UiLog "=== RESTORE WINDOWS SECURITY SELESAI! ==="
    } catch { Write-UiLog "ERROR Restore Security: $($_.Exception.Message)" }
    finally { Refresh-SecurityStatus; Set-AllButtonsEnabled $true }
})

$btnSecCpuApply.Add_Click({
    Set-AllButtonsEnabled $false
    try { Write-UiLog "=== CPU & SCAN THROTTLING (TARGET 1% / MIN 5% + LOW PRIORITY) ==="; Invoke-SecCpuThrottle }
    catch { Write-UiLog "ERROR CPU Throttle: $($_.Exception.Message)" }
    finally { Refresh-SecurityStatus; Set-AllButtonsEnabled $true }
})
$btnSecCpuReset.Add_Click({
    Set-AllButtonsEnabled $false
    try { Restore-SecCpuThrottle } catch { Write-UiLog "ERROR: $($_.Exception.Message)" }
    finally { Refresh-SecurityStatus; Set-AllButtonsEnabled $true }
})

$btnSecIdleApply.Add_Click({
    Set-AllButtonsEnabled $false
    try { Write-UiLog "=== IDLE-ONLY SCHEDULE & ANTI BOOT SPIKE ==="; Invoke-SecIdleSchedule }
    catch { Write-UiLog "ERROR Idle Schedule: $($_.Exception.Message)" }
    finally { Refresh-SecurityStatus; Set-AllButtonsEnabled $true }
})
$btnSecIdleReset.Add_Click({
    Set-AllButtonsEnabled $false
    try { Restore-SecIdleSchedule } catch { Write-UiLog "ERROR: $($_.Exception.Message)" }
    finally { Refresh-SecurityStatus; Set-AllButtonsEnabled $true }
})

$btnSecRamApply.Add_Click({
    Set-AllButtonsEnabled $false
    try { Write-UiLog "=== LIGHT SCAN SCOPE (HEMAT RAM) ==="; Invoke-SecLightScan }
    catch { Write-UiLog "ERROR Light Scan: $($_.Exception.Message)" }
    finally { Refresh-SecurityStatus; Set-AllButtonsEnabled $true }
})
$btnSecRamReset.Add_Click({
    Set-AllButtonsEnabled $false
    try { Restore-SecLightScan } catch { Write-UiLog "ERROR: $($_.Exception.Message)" }
    finally { Refresh-SecurityStatus; Set-AllButtonsEnabled $true }
})

$btnSecTelApply.Add_Click({
    Set-AllButtonsEnabled $false
    try { Write-UiLog "=== DEFENDER TELEMETRY OPTIMIZE ==="; Invoke-SecTelemetry }
    catch { Write-UiLog "ERROR Telemetry: $($_.Exception.Message)" }
    finally { Refresh-SecurityStatus; Set-AllButtonsEnabled $true }
})
$btnSecTrimCache.Add_Click({
    Set-AllButtonsEnabled $false
    try { Write-UiLog "=== TRIM DEFENDER SCAN CACHE & HISTORY ==="; Invoke-SecTrimCache }
    catch { Write-UiLog "ERROR Trim Cache: $($_.Exception.Message)" }
    finally { Refresh-SecurityStatus; Set-AllButtonsEnabled $true }
})
$btnSecTelReset.Add_Click({
    Set-AllButtonsEnabled $false
    try { Restore-SecTelemetry } catch { Write-UiLog "ERROR: $($_.Exception.Message)" }
    finally { Refresh-SecurityStatus; Set-AllButtonsEnabled $true }
})

$btnSecVbsOff.Add_Click({
    if ([System.Windows.MessageBox]::Show("Matikan Core Isolation (VBS & Memory Integrity / HVCI) untuk menghemat 5-15% CPU & RAM kernel?`n`nWindows Defender Antivirus & Firewall tetap aktif penuh. Membutuhkan 1x Restart PC.", "Konfirmasi Disable VBS/HVCI", 'YesNo', 'Question') -ne 'Yes') { return }
    Set-AllButtonsEnabled $false
    try { Write-UiLog "=== DISABLE CORE ISOLATION (VBS & HVCI) ==="; Invoke-SecDisableVbs }
    catch { Write-UiLog "ERROR Disable VBS: $($_.Exception.Message)" }
    finally { Refresh-SecurityStatus; Set-AllButtonsEnabled $true }
})
$btnSecVbsOn.Add_Click({
    Set-AllButtonsEnabled $false
    try { Write-UiLog "=== RESTORE CORE ISOLATION (VBS & HVCI) ==="; Restore-SecVbs }
    catch { Write-UiLog "ERROR Restore VBS: $($_.Exception.Message)" }
    finally { Refresh-SecurityStatus; Set-AllButtonsEnabled $true }
})

$btnSecExclAdd.Add_Click({
    $info = Get-DefenderRuntimeInfo
    if (-not $info.ServiceRunning) {
        Write-UiLog "PERINGATAN: Service Windows Defender (WinDefend) sedang tidak aktif. Aktifkan Defender dulu untuk mengatur Folder Exclusions."
        return
    }
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Pilih folder game / project / cache berat untuk dikecualikan dari scan berulang Defender (jangan pilih root C:\ atau Downloads)."
    $dlg.ShowNewFolderButton = $false
    if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $pick = $dlg.SelectedPath.TrimEnd('\')
    if ($pick -match '^[A-Za-z]:$' -or $pick -ieq $env:WINDIR -or $pick -ieq "$env:WINDIR\System32" -or $pick -ieq (Join-Path $env:USERPROFILE 'Downloads')) {
        [System.Windows.MessageBox]::Show("Demi keamanan sistem, mengecualikan root drive ($pick), folder Windows, atau folder Downloads diblokir.`n`nPilih subfolder game/project yang lebih spesifik.", "Keamanan Exclusion", 'OK', 'Warning') | Out-Null
        return
    }
    Set-AllButtonsEnabled $false
    try {
        Add-MpPreference -ExclusionPath $pick -ErrorAction Stop
        Write-UiLog "BERHASIL: Folder '$pick' ditambahkan ke Defender Exclusion Path."
    } catch { Write-UiLog "ERROR Add Exclusion: $($_.Exception.Message)" }
    finally { Refresh-SecurityStatus; Set-AllButtonsEnabled $true }
})

$btnSecExclList.Add_Click({
    $info = Get-DefenderRuntimeInfo
    if (-not $info.ServiceRunning -or $null -eq $info.Prefs) {
        Write-UiLog "Catatan: Service Windows Defender sedang tidak aktif, daftar exclusion tidak tersedia."
        return
    }
    $paths = @($info.Prefs.ExclusionPath | Where-Object { $_ })
    if ($paths.Count -eq 0) {
        Write-UiLog "Daftar Defender Exclusion Path: (kosong / belum ada folder dikecualikan)."
    } else {
        Write-UiLog "=== DAFTAR DEFENDER EXCLUSION PATH ($($paths.Count) folder) ==="
        foreach ($ep in $paths) { Write-UiLog "  - $ep" }
    }
})

$btnSecExclRem.Add_Click({
    $info = Get-DefenderRuntimeInfo
    if (-not $info.ServiceRunning) {
        Write-UiLog "PERINGATAN: Service Windows Defender sedang tidak aktif."
        return
    }
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Pilih folder yang ingin DIHAPUS dari daftar Exclusion Windows Defender:"
    $dlg.ShowNewFolderButton = $false
    if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $pick = $dlg.SelectedPath.TrimEnd('\')
    Set-AllButtonsEnabled $false
    try {
        Remove-MpPreference -ExclusionPath $pick -ErrorAction Stop
        Write-UiLog "BERHASIL: Folder '$pick' dihapus dari Defender Exclusion Path."
    } catch { Write-UiLog "ERROR Remove Exclusion: $($_.Exception.Message)" }
    finally { Refresh-SecurityStatus; Set-AllButtonsEnabled $true }
})

# ============================================================================
# AKSI TAB 5: REMOVE AI (DETAIL INSPECTOR + 1-KLIK REMOVE ALL AI)
# ============================================================================
$btnAiBack.Add_Click({
    $aiDetailView.Visibility = 'Collapsed'
    $aiGridView.Visibility   = 'Visible'
    $script:ActiveCatId      = $null
    Refresh-AiStatus
})

$btnDetailSelAll.Add_Click({  foreach ($r in $script:DetailCheckboxes) { $r.CheckBox.IsChecked = $true  } })
$btnDetailSelNone.Add_Click({ foreach ($r in $script:DetailCheckboxes) { $r.CheckBox.IsChecked = $false } })

$btnDetailApply.Add_Click({
    $picked = @($script:DetailCheckboxes | Where-Object { $_.CheckBox.IsChecked })
    if ($picked.Count -eq 0) { Write-UiLog "PERINGATAN: Pilih minimal 1 item AI untuk dihapus."; return }
    Set-AllButtonsEnabled $false
    try {
        Write-UiLog "=== REMOVE AI TERPILIH ($($detailCatTitle.Text): $($picked.Count) item) ==="
        $needExp = $false
        foreach ($r in $picked) {
            Invoke-ApplyAiItem $r.Item
            if ($r.Item.RestartExp) { $needExp = $true }
        }
        if ($needExp) { Restart-ExplorerSafe; Write-UiLog "Explorer dimulai ulang agar perubahan AI langsung berlaku." }
        Broadcast-SettingChange
        Write-UiLog "BERHASIL: $($picked.Count) item AI dibersihkan."
    } catch { Write-UiLog "ERROR Remove AI: $($_.Exception.Message)" }
    finally { Refresh-AiStatus; Set-AllButtonsEnabled $true }
})

$btnDetailRestore.Add_Click({
    $picked = @($script:DetailCheckboxes | Where-Object { $_.CheckBox.IsChecked })
    if ($picked.Count -eq 0) { Write-UiLog "PERINGATAN: Pilih minimal 1 item untuk dikembalikan."; return }
    Set-AllButtonsEnabled $false
    try {
        Write-UiLog "=== RESTORE AI POLICIES ($($detailCatTitle.Text): $($picked.Count) item) ==="
        $needExp = $false
        foreach ($r in $picked) {
            Invoke-RestoreAiItem $r.Item
            if ($r.Item.RestartExp) { $needExp = $true }
        }
        if ($needExp) { Restart-ExplorerSafe }
        Broadcast-SettingChange
        Write-UiLog "BERHASIL: $($picked.Count) item dikembalikan ke default."
    } catch { Write-UiLog "ERROR Restore AI: $($_.Exception.Message)" }
    finally { Refresh-AiStatus; Set-AllButtonsEnabled $true }
})

$btnNukeAllAi.Add_Click({
    if ([System.Windows.MessageBox]::Show("Hapus & matikan SEMUA 33 komponen AI & Copilot di Windows, Recall, Edge, Office (Word/Excel/PowerPoint/OneNote/Outlook/Publisher/Access), Paint, Notepad, Search/Widgets & paket Appx AI?`n`n(Word/Excel/PowerPoint desktop tetap utuh dan aman.)`n`nLanjutkan?", "Konfirmasi Remove All AI", 'YesNo', 'Warning') -ne 'Yes') { return }
    Set-AllButtonsEnabled $false
    try {
        Write-UiLog "============================================================"
        Write-UiLog "=== MEMULAI REMOVE ALL AI (33 ITEM - CTT + WINHANCE) ==="
        $needExp = $false
        foreach ($cat in $script:AiCategories) {
            Write-UiLog "--- Kategori: $($cat.Title) ---"
            foreach ($it in $cat.Items) {
                Invoke-ApplyAiItem $it
                if ($it.RestartExp) { $needExp = $true }
            }
        }
        if ($needExp) { Restart-ExplorerSafe; Write-UiLog "Explorer dimulai ulang." }
        Broadcast-SettingChange
        Write-UiLog "=== REMOVE ALL AI SELESAI! Restart Edge/Office & PC 1x untuk efek maksimal. ==="
    } catch { Write-UiLog "ERROR Remove All AI: $($_.Exception.Message)" }
    finally { Refresh-AllStatus; Refresh-AiStatus; Set-AllButtonsEnabled $true }
})

$btnRestoreAllAi.Add_Click({
    if ([System.Windows.MessageBox]::Show("Kembalikan seluruh policy AI & Copilot (Windows, Recall, Edge, Office, Paint, Notepad) ke default Windows?", "Konfirmasi Restore Policies", 'YesNo', 'Question') -ne 'Yes') { return }
    Set-AllButtonsEnabled $false
    try {
        Write-UiLog "=== RESTORE ALL AI POLICIES KE DEFAULT ==="
        $needExp = $false
        foreach ($cat in $script:AiCategories) {
            foreach ($it in $cat.Items) {
                Invoke-RestoreAiItem $it
                if ($it.RestartExp) { $needExp = $true }
            }
        }
        if ($needExp) { Restart-ExplorerSafe }
        Broadcast-SettingChange
        Write-UiLog "=== RESTORE ALL AI POLICIES SELESAI! ==="
    } catch { Write-UiLog "ERROR Restore All AI: $($_.Exception.Message)" }
    finally { Refresh-AllStatus; Refresh-AiStatus; Set-AllButtonsEnabled $true }
})

# ============================================================================
# EVENT NAVIGASI, REFRESH, LOG & LIFECYCLE
# ============================================================================
$tabUpdatesBtn.Add_Click({  Switch-ActiveTab 'Updates'  })
$tabCleaningBtn.Add_Click({ Switch-ActiveTab 'Cleaning' })
$tabRepairBtn.Add_Click({   Switch-ActiveTab 'Repair'   })
$tabSecurityBtn.Add_Click({ Switch-ActiveTab 'Security' })
$tabRemoveAiBtn.Add_Click({ Switch-ActiveTab 'RemoveAI' })

$refreshBtn.Add_Click({ Refresh-AllStatus -LogOrgSources; if ($script:ActiveTab -eq 'Security') { Refresh-SecurityStatus } elseif ($script:ActiveTab -eq 'RemoveAI') { Refresh-AiStatus -ForceRecall }; Write-UiLog "Semua status diperbarui." })
$clearLogBtn.Add_Click({ $logBox.Clear() })
$openLogBtn.Add_Click({
    if (Test-Path -LiteralPath $script:LastLogPath) { Start-Process -FilePath 'notepad.exe' -ArgumentList "`"$($script:LastLogPath)`"" -ErrorAction SilentlyContinue }
    else { Write-UiLog "File log belum tersedia: $($script:LastLogPath)" }
})
$openLogDirBtn.Add_Click({
    if (-not (Test-Path -LiteralPath $script:LogDir)) { New-Item -Path $script:LogDir -ItemType Directory -Force | Out-Null }
    Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$($script:LogDir)`"" -ErrorAction SilentlyContinue
})

$window.Add_Closing({
    param($s, $e)
    if ($script:BgBusy) {
        if ([System.Windows.MessageBox]::Show("Proses '$($script:BgJobName)' masih berjalan di background. Menutup sekarang tidak disarankan.`n`nTetap tutup?", "Proses Sedang Berjalan", 'YesNo', 'Warning') -ne 'Yes') {
            $e.Cancel = $true; return
        }
        if ($script:BgTimer) { $script:BgTimer.Stop() }
        if ($script:BgPS) { try { $script:BgPS.Stop(); $script:BgPS.Dispose() } catch {} }
    }
})

$window.Add_Closed({ Close-FileLogger })

$window.Add_ContentRendered({
    Refresh-AllStatus -LogOrgSources
    Write-UiLog "Siap digunakan. Sistem: $($script:OsProduct) $($script:OsVer) ($($script:OsEdition))."
    Write-UiLog "Log otomatis tersimpan di: $($script:LastLogPath)"
})

[void]$window.ShowDialog()
}
