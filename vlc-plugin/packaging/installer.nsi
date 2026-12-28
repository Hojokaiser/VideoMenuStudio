; Puts the plugin into an installed 64-bit VLC 3 for Windows. Made by ../package.sh
Target amd64-unicode
SetCompressor /SOLID lzma
!include MUI2.nsh
!include LogicLib.nsh
!include x64.nsh
!define NAME "MKV menus for VLC"
!define KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\MKVMenusForVLC"
Name "${NAME}"
OutFile "${OUT}"
RequestExecutionLevel admin
InstallDir "$PROGRAMFILES64\VideoLAN\VLC"
!define MUI_DIRECTORYPAGE_TEXT_TOP "Close VLC first. This is the folder of your VLC; normally it is found by itself."
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Function .onInit
  SetRegView 64
  ReadRegStr $0 HKLM "Software\VideoLAN\VLC" "InstallDir"
  ${If} $0 != ""
    StrCpy $INSTDIR $0
  ${EndIf}
FunctionEnd

Section
  SetRegView 64
  ${IfNot} ${FileExists} "$INSTDIR\libvlccore.dll"
    MessageBox MB_OK|MB_ICONSTOP "There is no VLC in this folder:$\r$\n$INSTDIR" /SD IDOK
    Abort "No VLC found."
  ${EndIf}
  GetDLLVersion "$INSTDIR\vlc.exe" $0 $1
  IntOp $2 $0 >> 16
  IntOp $2 $2 & 0xFFFF
  IntOp $3 $0 & 0xFFFF
  ${If} $2 != 3
  ${OrIf} $3 != 0
    MessageBox MB_OK|MB_ICONSTOP "This plugin is for VLC 3.0. The VLC in this folder is version $2.$3." /SD IDOK
    Abort "Another VLC version."
  ${EndIf}
  System::Call 'kernel32::GetBinaryTypeW(w "$INSTDIR\vlc.exe", *i .r4) i .r5'
  ${If} $4 != 6
    MessageBox MB_OK|MB_ICONSTOP "This plugin is for the 64-bit VLC. The VLC in this folder is another kind." /SD IDOK
    Abort "Not a 64-bit VLC."
  ${EndIf}
  SetOutPath "$INSTDIR\plugins\demux"
  ClearErrors
  File "${DLL}"
  ${If} ${Errors}
    Abort "The file could not be written. Close VLC and try again."
  ${EndIf}
  WriteUninstaller "$INSTDIR\Remove MKV menus.exe"
  WriteRegStr HKLM "${KEY}" "DisplayName" "${NAME}"
  WriteRegStr HKLM "${KEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKLM "${KEY}" "Publisher" "Hojokaiser"
  WriteRegStr HKLM "${KEY}" "UninstallString" '"$INSTDIR\Remove MKV menus.exe"'
  WriteRegDWORD HKLM "${KEY}" "NoModify" 1
  WriteRegDWORD HKLM "${KEY}" "NoRepair" 1
SectionEnd

Section Uninstall
  SetRegView 64
  Delete "$INSTDIR\plugins\demux\libmkvmenu_plugin.dll"
  Delete "$INSTDIR\Remove MKV menus.exe"
  DeleteRegKey HKLM "${KEY}"
SectionEnd
