; Run from the repository root with makensis -DVERSION=0.1.0 tools/release/windows.nsi
Unicode true
RequestExecutionLevel user
Name "Shotlet"
OutFile "..\..\dist\Shotlet-v${VERSION}-windows-x86_64-Setup.exe"
InstallDir "$LOCALAPPDATA\Programs\Shotlet"
Icon "..\..\assets\shotlet.ico"
UninstallIcon "..\..\assets\shotlet.ico"
SetCompressor /SOLID lzma
VIProductVersion "${VERSION}.0"
VIAddVersionKey "ProductName" "Shotlet"
VIAddVersionKey "FileDescription" "Shotlet Setup"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "LegalCopyright" "Shotlet contributors"
!define KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\Shotlet"
!include "MUI2.nsh"
!define MUI_ICON "..\..\assets\shotlet.ico"
!define MUI_UNICON "..\..\assets\shotlet.ico"
!insertmacro MUI_PAGE_LICENSE "..\..\LICENSE"
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

!include "print-screen.nsh"

!macro RequireClosed
  retry:
    FindWindow $0 "ShotletTray" "Shotlet tray"
    StrCmp $0 0 closed
    MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "Quit Shotlet from the notification area before continuing." /SD IDCANCEL IDRETRY retry
    Abort
  closed:
!macroend

Section "Shotlet"
  !insertmacro RequireClosed
  SetShellVarContext current
  SetOutPath "$INSTDIR"
  File "..\..\zig-out\release\x86_64-windows\bin\shotlet.exe"
  File "..\..\LICENSE"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  WriteRegStr HKCU "${KEY}" "DisplayName" "Shotlet"
  WriteRegStr HKCU "${KEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${KEY}" "DisplayIcon" "$INSTDIR\shotlet.exe,0"
  WriteRegStr HKCU "${KEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "${KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${KEY}" "NoRepair" 1
  SetOutPath "$PICTURES"
  Call ConfigurePrintScreen
SectionEnd

Section "Uninstall"
  !insertmacro RequireClosed
  SetShellVarContext current
  !insertmacro RestorePrintScreen
  Delete "$SMPROGRAMS\Shotlet.lnk"
  Delete /REBOOTOK "$INSTDIR\shotlet.exe"
  Delete "$INSTDIR\LICENSE"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  DeleteRegKey HKCU "${KEY}"
SectionEnd
