; Adds the plugin to every 64-bit and 32-bit VLC 3 on the PC, installed or portable. Made by ../package.sh
;   /S  without windows: all copies that are found     /REMOVE  take the plugin out     /VLC=folder  one more folder
Unicode true
SetCompressor /SOLID lzma
!include MUI2.nsh
!include LogicLib.nsh
!include x64.nsh
!include nsDialogs.nsh
!include FileFunc.nsh
!define NAME "MKV menus for VLC"
!define KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\MKVMenusForVLC"
!define DLL "plugins\demux\libmkvmenu_plugin.dll"
!define MAX 8
Name "${NAME}"
OutFile "${OUT}"
RequestExecutionLevel highest       ; an administrator is needed for an installed VLC, not for a portable one
VIProductVersion "${VERSION}.0.0"
VIAddVersionKey "ProductName" "${NAME}"
VIAddVersionKey "FileDescription" "DVD-style menus in MKV files, for VLC 3"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "LegalCopyright" "LGPL 2.1 or later"

Var N        ; how many copies of VLC were found
Var LIST     ; file with their folders, whether each is ticked, and the control of its tick box
Var WHAT     ; install or remove
Var GOOD
Var BAD
Var FIRST    ; folder of the first VLC that works, for the test menu
Var RESULT
Var TITLE
Var BOX
Var RADIO

!define MUI_FINISHPAGE_TITLE "$TITLE"
!define MUI_FINISHPAGE_TEXT "$RESULT"
!define MUI_FINISHPAGE_RUN
!define MUI_FINISHPAGE_RUN_TEXT "Open the test menu in VLC"
!define MUI_FINISHPAGE_RUN_FUNCTION OpenTest
Page custom ListPage ListLeave
!insertmacro MUI_PAGE_INSTFILES
!define MUI_PAGE_CUSTOMFUNCTION_SHOW FinishShow
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

; ---------------------------------------------------------------- finding VLC
; $R0 = a folder. Adds it when there is a VLC in it, or the copies inside a VLCPortable folder.
Function Add
  ${If} $R0 == ""
    Return
  ${EndIf}
  ${If} ${FileExists} "$R0\App\*.*"
    Push $R0
    StrCpy $R0 "$R0\App\vlc"
    Call AddOne
    Pop $R0
    Push $R0
    StrCpy $R0 "$R0\App\vlc_x64"
    Call AddOne
    Pop $R0
    Push $R0
    StrCpy $R0 "$R0\App\vlc_x32"
    Call AddOne
    Pop $R0
  ${EndIf}
  Call AddOne
FunctionEnd

Function AddOne
  ${IfNot} ${FileExists} "$R0\vlc.exe"
  ${OrIfNot} ${FileExists} "$R0\libvlccore.dll"
  ${OrIf} $N >= ${MAX}
    Return
  ${EndIf}
  GetFullPathName $R0 $R0
  StrCpy $R1 0
  ${While} $R1 < $N
    ReadINIStr $R2 $LIST "$R1" dir
    ${If} $R2 == $R0
      Return
    ${EndIf}
    IntOp $R1 $R1 + 1
  ${EndWhile}
  WriteINIStr $LIST "$N" dir "$R0"
  WriteINIStr $LIST "$N" on 1
  IntOp $N $N + 1
FunctionEnd

Function FindInstalled
  ${If} ${RunningX64}
    SetRegView 64
    ReadRegStr $R0 HKLM "Software\VideoLAN\VLC" "InstallDir"
    Call Add
    ReadRegStr $R0 HKCU "Software\VideoLAN\VLC" "InstallDir"
    Call Add
    StrCpy $R0 "$PROGRAMFILES64\VideoLAN\VLC"
    Call Add
  ${EndIf}
  SetRegView 32
  ReadRegStr $R0 HKLM "Software\VideoLAN\VLC" "InstallDir"
  Call Add
  StrCpy $R0 "$PROGRAMFILES32\VideoLAN\VLC"
  Call Add
FunctionEnd

; $R9 = a folder that may hold a portable VLC
Function LookIn
  StrCpy $R0 "$R9\VLCPortable"
  Call Add
  StrCpy $R0 "$R9\PortableApps\VLCPortable"
  Call Add
  StrCpy $R0 "$R9\PortableApps\PortableApps\VLCPortable"
  Call Add
  StrCpy $R0 "$R9\vlc"
  Call Add
  ; an unpacked zip: vlc-3.0.x, or vlc-3.0.x inside vlc-3.0.x-win64
  FindFirst $R3 $R4 "$R9\vlc-3*"
  ${While} $R4 != ""
    StrCpy $R0 "$R9\$R4"
    Call Add
    FindFirst $R5 $R6 "$R9\$R4\vlc-3*"
    ${If} $R6 != ""
      StrCpy $R0 "$R9\$R4\$R6"
      Call Add
    ${EndIf}
    FindClose $R5
    FindNext $R3 $R4
  ${EndWhile}
  FindClose $R3
FunctionEnd

Function LookInDrive
  StrCpy $R9 $9 2       ; "D:"
  Call LookIn
  Push $0
FunctionEnd

Function FindPortable
  StrCpy $R9 $EXEDIR
  Call LookIn
  GetFullPathName $R9 "$EXEDIR\.."
  Call LookIn
  GetFullPathName $R9 "$EXEDIR\..\.."
  Call LookIn
  SetShellVarContext current
  StrCpy $R9 $DESKTOP
  Call LookIn
  StrCpy $R9 $DOCUMENTS
  Call LookIn
  StrCpy $R9 $PROFILE
  Call LookIn
  StrCpy $R9 "$PROFILE\Downloads"
  Call LookIn
  StrCpy $R0 "$PROFILE\scoop\apps\vlc\current"
  Call Add
  ${GetDrives} "HDD+FDD" "LookInDrive"
FunctionEnd

Function GetVLC
  FindFirst $1 $2 "$EXEDIR\vlc-3*.exe"
  FindClose $1
  ${If} $2 != ""
    MessageBox MB_YESNO|MB_ICONQUESTION "No VLC was found. Install it now with $2?" /SD IDNO IDNO done
    ExecWait '"$EXEDIR\$2"'
    Goto done
  ${EndIf}
  nsExec::ExecToStack 'winget --version'
  Pop $1
  Pop $2
  ${If} $1 == 0
    MessageBox MB_YESNOCANCEL|MB_ICONQUESTION "No VLC was found.$\r$\n$\r$\nYes: download and install VLC now (with Windows' package manager).$\r$\nNo: I have a portable VLC and will show where it is." /SD IDNO IDYES get IDNO done
    Quit
    get:
    ExecWait 'winget install --id VideoLAN.VLC --exact --source winget'
  ${Else}
    MessageBox MB_YESNO|MB_ICONQUESTION "No VLC was found. Open VLC's website to get it? Run this setup again afterwards.$\r$\n$\r$\nNo: I have a portable VLC and will show where it is." /SD IDNO IDNO done
    ExecShell "open" "https://www.videolan.org/vlc/"
    Quit
  ${EndIf}
  done:
FunctionEnd

Function .onInit
  InitPluginsDir
  StrCpy $LIST "$PLUGINSDIR\list.ini"
  FileOpen $0 $LIST w
  FileWriteUTF16LE /BOM $0 "$\r$\n"
  FileClose $0
  StrCpy $N 0
  StrCpy $WHAT install
  ${GetParameters} $R7
  ClearErrors
  ${GetOptions} $R7 "/REMOVE" $R8
  ${IfNot} ${Errors}
    StrCpy $WHAT remove
  ${EndIf}
  ClearErrors
  ${GetOptions} $R7 "/VLC=" $R0
  ${IfNot} ${Errors}
    Call Add
  ${EndIf}
  Call FindInstalled
  Call FindPortable
  ${If} $N = 0
  ${AndIf} $WHAT == install
    Call GetVLC
    Call FindInstalled
  ${EndIf}
FunctionEnd

; ---------------------------------------------------------------- the first page
Function ListPage
  !insertmacro MUI_HEADER_TEXT "${NAME}" "Hand pointer, highlighted buttons and working arrow keys, as on a DVD"
  nsDialogs::Create 1018
  Pop $0
  ${If} $N = 0
    ${NSD_CreateLabel} 0 0 100% 24u "No VLC was found. Press the button to show where your portable VLC is."
  ${Else}
    ${NSD_CreateLabel} 0 0 100% 24u "These copies of VLC were found. Close VLC, then press Install. The right version for each is chosen by itself."
  ${EndIf}
  Pop $0
  StrCpy $R1 0
  StrCpy $R3 26
  ${While} $R1 < $N
    ReadINIStr $R2 $LIST "$R1" dir
    ${If} ${FileExists} "$R2\${DLL}"
      StrCpy $R2 "$R2  (has it)"
    ${EndIf}
    ${NSD_CreateCheckBox} 0 $R3u 100% 11u "$R2"
    Pop $BOX
    ReadINIStr $R4 $LIST "$R1" on
    ${NSD_SetState} $BOX $R4
    WriteINIStr $LIST "$R1" box $BOX
    IntOp $R3 $R3 + 11
    IntOp $R1 $R1 + 1
  ${EndWhile}
  ${NSD_CreateButton} 0 124u 90u 14u "Another VLC..."
  Pop $0
  ${NSD_OnClick} $0 Browse
  ${NSD_CreateRadioButton} 100u 126u 60u 11u "Install"
  Pop $0
  ${NSD_OnClick} $0 ChooseInstall
  ${If} $WHAT == install
    ${NSD_Check} $0
  ${EndIf}
  ${NSD_CreateRadioButton} 162u 126u 90u 11u "Remove the plugin"
  Pop $RADIO
  ${NSD_OnClick} $RADIO ChooseRemove
  ${If} $WHAT == remove
    ${NSD_Check} $RADIO
  ${EndIf}
  GetDlgItem $0 $HWNDPARENT 1
  SendMessage $0 ${WM_SETTEXT} 0 "STR:Install"
  ${If} $WHAT == remove
    SendMessage $0 ${WM_SETTEXT} 0 "STR:Remove"
  ${EndIf}
  nsDialogs::Show
FunctionEnd

Function ChooseInstall
  Pop $0
  StrCpy $WHAT install
  GetDlgItem $0 $HWNDPARENT 1
  SendMessage $0 ${WM_SETTEXT} 0 "STR:Install"
FunctionEnd

Function ChooseRemove
  Pop $0
  StrCpy $WHAT remove
  GetDlgItem $0 $HWNDPARENT 1
  SendMessage $0 ${WM_SETTEXT} 0 "STR:Remove"
FunctionEnd

Function KeepTicks
  StrCpy $R1 0
  ${While} $R1 < $N
    ReadINIStr $BOX $LIST "$R1" box
    ${NSD_GetState} $BOX $R4
    WriteINIStr $LIST "$R1" on $R4
    IntOp $R1 $R1 + 1
  ${EndWhile}
FunctionEnd

Function Browse
  Pop $0
  Call KeepTicks
  nsDialogs::SelectFolderDialog "Choose the folder of your VLC or VLCPortable" ""
  Pop $R9
  ${If} $R9 == error
    Return
  ${EndIf}
  StrCpy $R8 $N
  StrCpy $R0 $R9
  Call Add
  Call LookIn
  ${If} $R8 = $N
    MessageBox MB_OK|MB_ICONINFORMATION "There is no other VLC in this folder:$\r$\n$R9"
    Return
  ${EndIf}
  SendMessage $HWNDPARENT 0x408 0 0     ; show the page again, with the new line
  Abort
FunctionEnd

Function ListLeave
  Call KeepTicks
  StrCpy $R1 0
  StrCpy $R5 0
  ${While} $R1 < $N
    ReadINIStr $R4 $LIST "$R1" on
    ${If} $R4 = 1
      StrCpy $R5 1
    ${EndIf}
    IntOp $R1 $R1 + 1
  ${EndWhile}
  ${If} $R5 = 0
    MessageBox MB_OK|MB_ICONINFORMATION "Tick at least one VLC first."
    Abort
  ${EndIf}
FunctionEnd

; ---------------------------------------------------------------- the work
; $R0 = folder of a VLC; $R2 = "" when it went well, or what is wrong
Function Install
  StrCpy $R2 ""
  GetDLLVersion "$R0\libvlccore.dll" $0 $1
  GetDLLVersion "$R0\vlc.exe" $0 $1
  IntOp $2 $0 >> 16
  IntOp $2 $2 & 0xFFFF
  IntOp $3 $0 & 0xFFFF
  ${If} $2 != 3
  ${OrIf} $3 != 0
    StrCpy $R2 "is version $2.$3, but the plugin is for VLC 3.0"
    Return
  ${EndIf}
  ; the kind of processor, from the header of the program
  FileOpen $5 "$R0\libvlccore.dll" r
  FileSeek $5 60
  FileReadByte $5 $6
  FileReadByte $5 $7
  IntOp $7 $7 << 8
  IntOp $6 $6 | $7
  IntOp $6 $6 + 4
  FileSeek $5 $6
  FileReadByte $5 $6
  FileReadByte $5 $7
  FileClose $5
  IntOp $7 $7 << 8
  IntOp $4 $6 | $7
  again:
  SetOutPath "$R0\plugins\demux"
  SetOverwrite try
  ClearErrors
  ${If} $4 = 0x8664
    File "${DLLS}/win64/libmkvmenu_plugin.dll"
  ${ElseIf} $4 = 0x014C
    File "${DLLS}/win32/libmkvmenu_plugin.dll"
  ${Else}
    StrCpy $R2 "is not for Intel or AMD processors"
    Return
  ${EndIf}
  ${If} ${Errors}
    SetOutPath $PLUGINSDIR
    MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "The file could not be written to$\r$\n$R0$\r$\n$\r$\nClose VLC and try again. For an installed VLC you need an administrator." /SD IDCANCEL IDRETRY again
    StrCpy $R2 "could not be changed"
    Return
  ${EndIf}
  SetOutPath $PLUGINSDIR
  Delete "$R0\Remove MKV menus.exe"       ; from version 1.1
  ; plays the test menu for two seconds without a window, and reads in VLC's log whether it chose the plugin
  DetailPrint "Checking $R0"
  Delete "$PLUGINSDIR\vlc.log"
  nsExec::Exec /TIMEOUT=90000 '"$R0\vlc.exe" -I dummy --dummy-quiet --vout dummy --aout dummy --ignore-config --no-one-instance --run-time 2 --file-logging --log-verbose 2 --logfile "$PLUGINSDIR\vlc.log" "$INSTDIR\Menu test.mkv" vlc://quit'
  Pop $0
  StrCpy $R2 "does not use the plugin"
  ClearErrors
  FileOpen $5 "$PLUGINSDIR\vlc.log" r
  ${IfNot} ${Errors}
    ${Do}
      ClearErrors
      FileRead $5 $6
      ${If} ${Errors}
        ${Break}
      ${EndIf}
      ${If} $6 == '$\r$\n'
        ${Continue}
      ${EndIf}
      StrCpy $7 0
      ${Do}
        StrCpy $8 $6 28 $7
        ${If} $8 == 'using demux module "mkvmenu"'
          StrCpy $R2 ""
          ${Break}
        ${EndIf}
        IntOp $7 $7 + 1
      ${LoopUntil} $7 > 40
      ${If} $R2 == ""
        ${Break}
      ${EndIf}
    ${Loop}
    FileClose $5
  ${EndIf}
FunctionEnd

Function Remove
  StrCpy $R2 ""
  ClearErrors
  Delete "$R0\${DLL}"
  Delete "$R0\Remove MKV menus.exe"
  ${If} ${FileExists} "$R0\${DLL}"
    StrCpy $R2 "could not be changed. Close VLC and try again"
  ${EndIf}
FunctionEnd

Section
  SetRegView 32
  StrCpy $RESULT ""
  StrCpy $GOOD 0
  StrCpy $BAD 0
  UserInfo::GetAccountType
  Pop $0
  ${If} $0 == Admin
    SetShellVarContext all
    StrCpy $INSTDIR "$PROGRAMFILES\${NAME}"
  ${Else}
    SetShellVarContext current
    StrCpy $INSTDIR "$LOCALAPPDATA\${NAME}"
  ${EndIf}
  ${If} $N = 0
    SetErrorLevel 2
    Abort "No VLC was found."
  ${EndIf}
  ${If} $WHAT == install
    SetOutPath $INSTDIR
    SetOverwrite on
    File "${TEST}"
  ${EndIf}
  StrCpy $R1 0
  ${While} $R1 < $N
    ReadINIStr $R0 $LIST "$R1" dir
    ReadINIStr $R4 $LIST "$R1" on
    ${If} $R4 = 1
      ${If} $WHAT == install
        Call Install
      ${Else}
        Call Remove
      ${EndIf}
      ${If} $R2 == ""
        IntOp $GOOD $GOOD + 1
        DetailPrint "OK: $R0"
        ${If} $FIRST == ""
          StrCpy $FIRST $R0
        ${EndIf}
        ${If} $WHAT == install
          WriteRegStr SHCTX "${KEY}" "Folder$R1" $R0
        ${EndIf}
      ${Else}
        IntOp $BAD $BAD + 1
        DetailPrint "PROBLEM: $R0 $R2"
        StrCpy $RESULT "$RESULT$R0 $R2.$\r$\n$\r$\n"
      ${EndIf}
    ${EndIf}
    IntOp $R1 $R1 + 1
  ${EndWhile}
  ${If} $BAD > 0
    StrCpy $TITLE "Not everything worked"
    SetErrorLevel 2
  ${ElseIf} $WHAT == install
    StrCpy $TITLE "MKV menus are installed"
    StrCpy $RESULT "Checked in VLC: it works.$\r$\n$\r$\nIn a menu the pointer becomes a hand over a button. After an update of VLC Portable, run this setup once more."
  ${Else}
    StrCpy $TITLE "The plugin is removed"
    StrCpy $RESULT "VLC is as it was before."
  ${EndIf}
  ${If} $WHAT == install
    WriteUninstaller "$INSTDIR\Remove.exe"
    WriteRegStr SHCTX "${KEY}" "DisplayName" "${NAME}"
    WriteRegStr SHCTX "${KEY}" "DisplayVersion" "${VERSION}"
    WriteRegStr SHCTX "${KEY}" "Publisher" "Hojokaiser"
    WriteRegStr SHCTX "${KEY}" "UninstallString" '"$INSTDIR\Remove.exe"'
    WriteRegDWORD SHCTX "${KEY}" "NoModify" 1
    WriteRegDWORD SHCTX "${KEY}" "NoRepair" 1
  ${ElseIf} $BAD = 0
    Delete "$INSTDIR\Menu test.mkv"
    Delete "$INSTDIR\Menu test.lnk"
    Delete "$INSTDIR\Remove.exe"
    SetOutPath $TEMP
    RMDir "$INSTDIR"
    DeleteRegKey SHCTX "${KEY}"
  ${EndIf}
SectionEnd

Function FinishShow
  ${If} $WHAT == remove
  ${OrIf} $FIRST == ""
    SendMessage $mui.FinishPage.Run ${BM_SETCHECK} 0 0
    ShowWindow $mui.FinishPage.Run ${SW_HIDE}
  ${EndIf}
FunctionEnd

Function OpenTest       ; through the desktop, so that VLC doesn't run as administrator
  SetOutPath $FIRST
  CreateShortcut "$INSTDIR\Menu test.lnk" "$FIRST\vlc.exe" '"$INSTDIR\Menu test.mkv"'
  Exec '"$WINDIR\explorer.exe" "$INSTDIR\Menu test.lnk"'
FunctionEnd

Function un.onInit
  UserInfo::GetAccountType
  Pop $0
  ${If} $0 == Admin
    SetShellVarContext all
  ${EndIf}
FunctionEnd

Section Uninstall
  SetRegView 32
  StrCpy $R1 0
  ${While} $R1 < ${MAX}
    ReadRegStr $R0 SHCTX "${KEY}" "Folder$R1"
    ${If} $R0 != ""
      Delete "$R0\${DLL}"
      ${If} ${FileExists} "$R0\${DLL}"
        MessageBox MB_OK|MB_ICONSTOP "The plugin in$\r$\n$R0$\r$\ncould not be removed. Close VLC and try again." /SD IDOK
        SetErrorLevel 2
        Abort "Close VLC and try again."
      ${EndIf}
    ${EndIf}
    IntOp $R1 $R1 + 1
  ${EndWhile}
  Delete "$INSTDIR\Menu test.mkv"
  Delete "$INSTDIR\Menu test.lnk"
  Delete "$INSTDIR\Remove.exe"
  RMDir "$INSTDIR"
  DeleteRegKey SHCTX "${KEY}"
SectionEnd
