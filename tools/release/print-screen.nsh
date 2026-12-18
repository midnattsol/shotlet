; Only change the current user's binding after an explicit opt-in.
!define KBD "Control Panel\Keyboard"
!define SNIP "PrintScreenKeyForSnippingEnabled"
!define STARTLINK "$SMSTARTUP\Shotlet.lnk"
!include "LogicLib.nsh"
!include "FileFunc.nsh"

!macro RestorePrintScreen
  ReadRegDWORD $0 HKCU "${KEY}" "OwnsPrintScreen"
  ${If} $0 == 1
    Delete "${STARTLINK}"
    ReadRegDWORD $1 HKCU "${KBD}" "${SNIP}"
    ; Never revert a later change made by the user.
    ${If} $1 == 0
      ClearErrors
      ReadRegDWORD $2 HKCU "${KEY}" "PreviousSnipping"
      ${If} ${Errors}
        DeleteRegValue HKCU "${KBD}" "${SNIP}"
      ${Else}
        WriteRegDWORD HKCU "${KBD}" "${SNIP}" $2
      ${EndIf}
    ${EndIf}
    DeleteRegValue HKCU "${KEY}" "OwnsPrintScreen"
    DeleteRegValue HKCU "${KEY}" "PreviousSnipping"
  ${EndIf}
!macroend

Function ConfigurePrintScreen
  ${GetParameters} $R0
  ClearErrors
  ${GetOptions} $R0 "/PRINTSCREEN=" $R1
  ${IfNot} ${Errors}
    StrCmp $R1 "1" enable
    StrCmp $R1 "0" disable
  ${EndIf}
  IfSilent keep
  MessageBox MB_YESNO|MB_ICONQUESTION|MB_DEFBUTTON2 "Use Print Screen to select an area with Shotlet? This turns off the Windows screen snipping shortcut and starts Shotlet now and at sign-in. Select No to keep Windows in control." IDYES enable
  disable:
    !insertmacro RestorePrintScreen
    Goto keep
  enable:
    ReadRegDWORD $0 HKCU "${KEY}" "OwnsPrintScreen"
    ${If} $0 != 1
      ClearErrors
      ReadRegDWORD $1 HKCU "${KBD}" "${SNIP}"
      ${IfNot} ${Errors}
        WriteRegDWORD HKCU "${KEY}" "PreviousSnipping" $1
      ${EndIf}
    ${EndIf}
    ClearErrors
    WriteRegDWORD HKCU "${KEY}" "OwnsPrintScreen" 1
    WriteRegDWORD HKCU "${KBD}" "${SNIP}" 0
    CreateShortcut "${STARTLINK}" "$INSTDIR\shotlet.exe" "daemon --print-screen" "$INSTDIR\shotlet.exe" 0
    ${If} ${Errors}
      !insertmacro RestorePrintScreen
      MessageBox MB_OK|MB_ICONEXCLAMATION "Could not enable Print Screen. Use Ctrl+Shift+A instead." /SD IDOK
      Goto keep
    ${EndIf}
    System::Call 'user32::SendMessageTimeoutW(p 0xffff, i 0x1a, p 0, w "Control Panel\Keyboard", i 2, i 250, p 0)'
    IfSilent keep
    Exec '"$INSTDIR\shotlet.exe" daemon --print-screen'
  keep:
    ReadRegDWORD $0 HKCU "${KEY}" "OwnsPrintScreen"
    ${If} $0 == 1
      CreateShortcut "$SMPROGRAMS\Shotlet.lnk" "$INSTDIR\shotlet.exe" "daemon --print-screen" "$INSTDIR\shotlet.exe" 0
    ${Else}
      CreateShortcut "$SMPROGRAMS\Shotlet.lnk" "$INSTDIR\shotlet.exe" "daemon" "$INSTDIR\shotlet.exe" 0
    ${EndIf}
FunctionEnd
