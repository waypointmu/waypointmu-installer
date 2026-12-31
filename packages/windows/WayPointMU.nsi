; WayPointMU for Windows: the desktop client and its signed libraries, installed per machine.
; Built by scripts/build-windows.sh, which passes every -D below (nothing here is read from a Wails project).
;
;   -DOUT_FILE=...        the setup .exe to write
;   -DCLIENT_EXE=...      the released WaypointMU.exe (installed as waypointmu-client.exe, the name the client's
;                         own installers have always used, so this installs over an older one)
;   -DLIBS_DIR=...        a folder of the verified seed .mudcpk files (scripts/resolve-libs.py)
;   -DAPP_VERSION=...     the installer's version, e.g. 0.4.5-beta.3 (shown in Add/Remove Programs)
;   -DAPP_VERSION_NUM=... a.b.c.d for the file's version resource, e.g. 0.4.5.3
;   -DCLIENT_VERSION=...  the client's version it carries
;   -DICON_FILE=...       icon.ico
;
; Same install place, shortcut names and uninstall key as the Wails-made installer this replaces, so an old install
; is upgraded in place. Silent: setup.exe /S [/D=C:\where] (see README).
Unicode true
ManifestDPIAware true
RequestExecutionLevel admin

!macro NeedDefine name
  !ifndef ${name}
    !error "WayPointMU.nsi needs ${name} (use scripts/build-windows.sh)"
  !endif
!macroend
!insertmacro NeedDefine OUT_FILE
!insertmacro NeedDefine CLIENT_EXE
!insertmacro NeedDefine LIBS_DIR
!insertmacro NeedDefine APP_VERSION
!insertmacro NeedDefine APP_VERSION_NUM
!insertmacro NeedDefine CLIENT_VERSION
!insertmacro NeedDefine ICON_FILE

!define COMPANY   "itsnotyoutoday"
!define PRODUCT   "WaypointMU"
!define EXE_NAME  "waypointmu-client.exe"
; pinned (not derived) so a rename above cannot move an installed copy's uninstall entry
!define UNINST_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\itsnotyoutodayWaypointMU"
; the toast identity the client registers per user on its first notification (internal/platform/native_windows.go)
!define AUMID_KEY "Software\Classes\AppUserModelId\WaypointMU"
!define SCHEME_KEY "Software\Classes\wpmu"
!define WEBVIEW2_KEY "SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}"

!include "MUI2.nsh"
!include "x64.nsh"
!include "WinVer.nsh"
!include "FileFunc.nsh"
!include "LogicLib.nsh"

VIProductVersion "${APP_VERSION_NUM}"
VIFileVersion    "${APP_VERSION_NUM}"
VIAddVersionKey "CompanyName"     "${COMPANY}"
VIAddVersionKey "FileDescription" "${PRODUCT} Setup"
VIAddVersionKey "ProductVersion"  "${APP_VERSION}"
VIAddVersionKey "FileVersion"     "${APP_VERSION}"
VIAddVersionKey "LegalCopyright"  "Copyright 2026 Rick Bird. GPL-3.0-or-later."
VIAddVersionKey "ProductName"     "${PRODUCT}"

Name "${PRODUCT}"
OutFile "${OUT_FILE}"
InstallDir "$PROGRAMFILES64\${COMPANY}\${PRODUCT}"
ShowInstDetails show
ShowUninstDetails show

!define MUI_ICON "${ICON_FILE}"
!define MUI_UNICON "${ICON_FILE}"
!define MUI_ABORTWARNING
!define MUI_FINISHPAGE_NOAUTOCLOSE
; no "Run WaypointMU" tick on the last page: setup runs elevated and would start the program as administrator
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

; Is the program running? Sets $0 to 0 when it is. tasklist is in every Windows; find sets 0 on a match.
!macro DefCheckRunning un
Function ${un}WpmuIsRunning
  nsExec::ExecToStack 'cmd /c tasklist /FI "IMAGENAME eq ${EXE_NAME}" /NH | find /I "${EXE_NAME}"'
  Pop $0
FunctionEnd
!macroend
!insertmacro DefCheckRunning ""
!insertmacro DefCheckRunning "un."

; Stops (silent: fails with exit code 5) while WaypointMU runs: replacing the program or its libraries under it would
; break the running copy and the file in use cannot be replaced anyway. Interactive: close it and Retry.
!macro DefRequireClosed un
Function ${un}WpmuRequireClosed
  again:
  Call ${un}WpmuIsRunning
  ${If} $0 == 0
    IfSilent 0 ask
      SetErrorLevel 5
      Abort "WaypointMU is running."
    ask:
    MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "WaypointMU is running. Close every WaypointMU window, then choose Retry." IDRETRY again
    Abort
  ${EndIf}
FunctionEnd
!macroend
!insertmacro DefRequireClosed ""
!insertmacro DefRequireClosed "un."

Function .onInit
  ${IfNot} ${AtLeastWin10}
    IfSilent 0 +3
      SetErrorLevel 64
      Abort
    MessageBox MB_OK|MB_ICONSTOP "WaypointMU needs Windows 10 (Server 2016) or later."
    Abort
  ${EndIf}
  ${IfNot} ${IsNativeAMD64}
    IfSilent 0 +3
      SetErrorLevel 65
      Abort
    MessageBox MB_OK|MB_ICONSTOP "This WaypointMU setup is for 64-bit Windows on x64 processors."
    Abort
  ${EndIf}
  SetRegView 64
  SetShellVarContext all
  ; an existing install (this setup's, or the older Wails-made one) is upgraded where it is: the folder it was put in
  ReadRegStr $0 HKLM "${UNINST_KEY}" "InstallLocation"
  ${If} $0 == ""
    ReadRegStr $1 HKLM "${UNINST_KEY}" "UninstallString"   ; "C:\...\uninstall.exe", quoted
    ${If} $1 != ""
      StrCpy $1 $1 -14 1                                    ; drop the leading quote and \uninstall.exe"
      ${If} ${FileExists} "$1\${EXE_NAME}"
        StrCpy $0 $1
      ${EndIf}
    ${EndIf}
  ${EndIf}
  ${If} $0 != ""
    StrCpy $INSTDIR $0
  ${EndIf}
  Call WpmuRequireClosed
FunctionEnd

; The WebView2 runtime draws the client's window. Windows 11 and updated Windows 10 have it. If not, fetch Microsoft's
; bootstrapper and run it only if its Authenticode signature is valid; if that fails say so and carry on.
Function WpmuWebView2
  SetRegView 64
  ReadRegStr $0 HKLM "${WEBVIEW2_KEY}" "pv"
  ${If} $0 != ""
    Return
  ${EndIf}
  ReadRegStr $0 HKCU "Software\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}" "pv"
  ${If} $0 != ""
    Return
  ${EndIf}
  DetailPrint "Installing: WebView2 Runtime"
  InitPluginsDir
  StrCpy $2 "$PLUGINSDIR\MicrosoftEdgeWebview2Setup.exe"
  nsExec::ExecToLog 'powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$$ErrorActionPreference=$\'Stop$\'; [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; Invoke-WebRequest -UseBasicParsing -Uri https://go.microsoft.com/fwlink/p/?LinkId=2124703 -OutFile $\"$2$\"; if ((Get-AuthenticodeSignature $\"$2$\").Status -ne $\'Valid$\') { throw $\'bad signature$\' }"'
  Pop $0
  ${If} $0 == 0
    ExecWait '"$2" /silent /install' $0
  ${Else}
    DetailPrint "Could not download the WebView2 Runtime (code $0). If WaypointMU does not open, install it from https://developer.microsoft.com/microsoft-edge/webview2/"
  ${EndIf}
FunctionEnd

Section "WaypointMU" SecMain
  SetShellVarContext all
  SetRegView 64
  Call WpmuWebView2

  SetOutPath "$INSTDIR"
  File "/oname=${EXE_NAME}" "${CLIENT_EXE}"

  ; The signed libraries the client ships with. The program finds them here (pkg.ShippedDirs) and installs the ones
  ; the user's own data folder (%APPDATA%\WaypointMU) lacks at its first start, offline. Setup runs elevated, so it
  ; does not write to a user's folder itself. Old versions are cleared first so an upgrade leaves exactly this set.
  RMDir /r "$INSTDIR\libs"
  SetOutPath "$INSTDIR\libs"
  File "${LIBS_DIR}\*.mudcpk"
  SetOutPath "$INSTDIR"

  CreateShortCut "$SMPROGRAMS\${PRODUCT}.lnk" "$INSTDIR\${EXE_NAME}"
  CreateShortCut "$DESKTOP\${PRODUCT}.lnk" "$INSTDIR\${EXE_NAME}"

  ; wpmu:// links open in the client. --link comes first: the client reads the one argument after it and nothing
  ; else, so a link cannot add options of its own.
  WriteRegStr HKLM "${SCHEME_KEY}" "" "URL:WaypointMU link"
  WriteRegStr HKLM "${SCHEME_KEY}" "URL Protocol" ""
  WriteRegStr HKLM "${SCHEME_KEY}\DefaultIcon" "" "$INSTDIR\${EXE_NAME},0"
  WriteRegStr HKLM "${SCHEME_KEY}\shell\open\command" "" '"$INSTDIR\${EXE_NAME}" --link "%1"'

  WriteUninstaller "$INSTDIR\uninstall.exe"
  WriteRegStr HKLM "${UNINST_KEY}" "Publisher" "${COMPANY}"
  WriteRegStr HKLM "${UNINST_KEY}" "DisplayName" "${PRODUCT}"
  WriteRegStr HKLM "${UNINST_KEY}" "DisplayVersion" "${APP_VERSION}"
  WriteRegStr HKLM "${UNINST_KEY}" "DisplayIcon" "$INSTDIR\${EXE_NAME}"
  WriteRegStr HKLM "${UNINST_KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKLM "${UNINST_KEY}" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegStr HKLM "${UNINST_KEY}" "QuietUninstallString" '"$INSTDIR\uninstall.exe" /S'
  WriteRegStr HKLM "${UNINST_KEY}" "ClientVersion" "${CLIENT_VERSION}"
  WriteRegDWORD HKLM "${UNINST_KEY}" "NoModify" 1
  WriteRegDWORD HKLM "${UNINST_KEY}" "NoRepair" 1
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0
  WriteRegDWORD HKLM "${UNINST_KEY}" "EstimatedSize" "$0"
SectionEnd

Function un.onInit
  SetRegView 64
  SetShellVarContext all
  Call un.WpmuRequireClosed
FunctionEnd

; Removes what setup put there, file by file (never a recursive delete of the folder the user picked), and leaves each
; user's data folder (%APPDATA%\WaypointMU: settings, worlds, installed libraries) alone.
Section "Uninstall"
  SetShellVarContext all
  SetRegView 64
  Delete "$INSTDIR\${EXE_NAME}"
  RMDir /r "$INSTDIR\libs"
  Delete "$INSTDIR\uninstall.exe"
  RMDir "$INSTDIR"
  Delete "$SMPROGRAMS\${PRODUCT}.lnk"
  Delete "$DESKTOP\${PRODUCT}.lnk"
  DeleteRegKey HKCU "${AUMID_KEY}"
  DeleteRegKey HKLM "${UNINST_KEY}"
  DeleteRegKey HKLM "${SCHEME_KEY}"
SectionEnd
