; Windows installer of Video Menu Studio. Made by ../../odin/package.sh installer
Target amd64-unicode
SetCompressor /SOLID lzma
!include MUI2.nsh
!include FileFunc.nsh
!include LogicLib.nsh
!define NAME "Video Menu Studio"
!define EXE "Video Menu Studio.exe"
!define KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\VideoMenuStudio"
Name "${NAME}"
OutFile "${OUT}"
; for this user only, so Windows asks for no administrator password
RequestExecutionLevel user
InstallDir "$LOCALAPPDATA\Programs\${NAME}"
InstallDirRegKey HKCU "${KEY}" "InstallLocation"
!define MUI_ICON "${ICON}"
!define MUI_UNICON "${ICON}"
!define MUI_FINISHPAGE_RUN "$INSTDIR\${EXE}"
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Section "${NAME}"
  SectionIn RO
  ; never touch a folder that holds something else
  ${If} ${FileExists} "$INSTDIR\*.*"
  ${AndIfNot} ${FileExists} "$INSTDIR\${EXE}"
    FindFirst $0 $1 "$INSTDIR\*"
    ${DoWhile} $1 != ""
      ${If} $1 != "."
      ${AndIf} $1 != ".."
        FindClose $0
        MessageBox MB_OK|MB_ICONSTOP "This folder already holds other files:$\r$\n$INSTDIR$\r$\n$\r$\nStart again and choose a new or empty folder." /SD IDOK
        Abort "The folder is not empty."
      ${EndIf}
      FindNext $0 $1
    ${Loop}
    FindClose $0
  ${EndIf}
  ; replace the program parts of an older version
  RMDir /r "$INSTDIR\app"
  RMDir /r "$INSTDIR\bin"
  RMDir /r "$INSTDIR\lib"
  RMDir /r "$INSTDIR\share"
  RMDir /r "$INSTDIR\etc"
  RMDir /r "$INSTDIR\tools"
  RMDir /r "$INSTDIR\parts"
  RMDir /r "$INSTDIR\fonts"
  SetOutPath "$INSTDIR"
  File /r "${SOURCE}\*"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$SMPROGRAMS\${NAME}.lnk" "$INSTDIR\${EXE}" "" "$INSTDIR\video-menu-studio.ico"
  WriteRegStr HKCU "Software\Classes\.menustudio" "" "VideoMenuStudio.Project"
  WriteRegStr HKCU "Software\Classes\VideoMenuStudio.Project" "" "${NAME} project"
  WriteRegStr HKCU "Software\Classes\VideoMenuStudio.Project\DefaultIcon" "" "$INSTDIR\video-menu-studio.ico"
  WriteRegStr HKCU "Software\Classes\VideoMenuStudio.Project\shell\open\command" "" '"$INSTDIR\${EXE}" "%1"'
  WriteRegStr HKCU "${KEY}" "DisplayName" "${NAME}"
  WriteRegStr HKCU "${KEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${KEY}" "DisplayIcon" "$INSTDIR\video-menu-studio.ico"
  WriteRegStr HKCU "${KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${KEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "${KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${KEY}" "NoRepair" 1
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0
  WriteRegDWORD HKCU "${KEY}" "EstimatedSize" "$0"
SectionEnd

Section /o "Desktop shortcut"
  CreateShortcut "$DESKTOP\${NAME}.lnk" "$INSTDIR\${EXE}" "" "$INSTDIR\video-menu-studio.ico"
SectionEnd

Section "Uninstall"
  ; only what the installer put there: projects and settings stay
  ${IfNot} ${FileExists} "$INSTDIR\${EXE}"
    Abort "Video Menu Studio was not found here."
  ${EndIf}
  RMDir /r "$INSTDIR\app"
  RMDir /r "$INSTDIR\bin"
  RMDir /r "$INSTDIR\lib"
  RMDir /r "$INSTDIR\share"
  RMDir /r "$INSTDIR\etc"
  RMDir /r "$INSTDIR\licenses"
  RMDir /r "$INSTDIR\tools"
  RMDir /r "$INSTDIR\parts"
  RMDir /r "$INSTDIR\fonts"
  Delete "$INSTDIR\SDL3.dll"
  Delete "$INSTDIR\libiconv-2.dll"
  Delete "$INSTDIR\updates.txt"
  Delete "$INSTDIR\README.md"
  Delete "$INSTDIR\VERSION"
  Delete "$INSTDIR\${EXE}"
  Delete "$INSTDIR\video-menu-studio.ico"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  Delete "$SMPROGRAMS\${NAME}.lnk"
  Delete "$DESKTOP\${NAME}.lnk"
  DeleteRegKey HKCU "Software\Classes\.menustudio"
  DeleteRegKey HKCU "Software\Classes\VideoMenuStudio.Project"
  DeleteRegKey HKCU "${KEY}"
SectionEnd
