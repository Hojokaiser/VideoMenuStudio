; The .paf.exe: installs into a PortableApps folder. Writes nothing to the registry.
; The PortableApps.com menu starts it with /DESTINATION="X:\PortableApps\"
Target amd64-unicode
SetCompressor /SOLID lzma
!include MUI2.nsh
!include FileFunc.nsh
!include LogicLib.nsh
!define NAME "Video Menu Studio Portable"
!define FOLDER "VideoMenuStudioPortable"
Name "${NAME}"
Caption "${NAME} | PortableApps.com Format"
OutFile "${OUT}"
RequestExecutionLevel user
InstallDir ""
VIProductVersion "${VERSION4}"
VIAddVersionKey "ProductName" "${NAME}"
VIAddVersionKey "FileDescription" "${NAME}"
VIAddVersionKey "FileVersion" "${VERSION4}"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "LegalCopyright" ""
VIAddVersionKey "PortableApps.comFormatVersion" "3.9"
VIAddVersionKey "PortableApps.comAppID" "VideoMenuStudioPortable-hojokaiser"
!define MUI_ICON "${ICON}"
!define MUI_FINISHPAGE_RUN "$INSTDIR\VideoMenuStudioPortable.exe"
!define MUI_DIRECTORYPAGE_TEXT_TOP "The app and its settings stay together in this folder. Nothing is installed in Windows itself. If you use the PortableApps.com menu, choose its PortableApps folder."
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!define MUI_PAGE_CUSTOMFUNCTION_PRE CloseByItself
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_LANGUAGE "English"

Var Auto

Function LookOnDrive
  ${If} $INSTDIR == ""
  ${AndIf} ${FileExists} "$9PortableApps\*.*"
    StrCpy $INSTDIR "$9PortableApps\${FOLDER}"
  ${EndIf}
  Push $0
FunctionEnd

Function .onInit
  ${GetParameters} $R0
  ClearErrors
  ${GetOptions} $R0 "/DESTINATION=" $R1
  ${IfNot} ${Errors}
  ${AndIf} $R1 != ""
    StrCpy $R2 $R1 1 -1
    ${If} $R2 != "\"
      StrCpy $R1 "$R1\"
    ${EndIf}
    StrCpy $INSTDIR "$R1${FOLDER}"
  ${EndIf}
  ClearErrors
  ${GetOptions} $R0 "/AUTOCLOSE=" $R1
  ${IfNot} ${Errors}
  ${AndIf} $R1 == "true"
    StrCpy $Auto 1
  ${EndIf}
  ${If} $INSTDIR == ""
    ${GetDrives} "FDD+HDD" "LookOnDrive"
  ${EndIf}
  ${If} $INSTDIR == ""
    StrCpy $INSTDIR "$PROFILE\PortableApps\${FOLDER}"
  ${EndIf}
FunctionEnd

Function CloseByItself
  ${If} $Auto == 1
    Abort
  ${EndIf}
FunctionEnd

Function .onVerifyInstDir ; choosing the PortableApps folder itself is fine too
  ${GetFileName} "$INSTDIR" $0
  ${If} $0 == ""
    Abort
  ${EndIf}
FunctionEnd

Section
  ${GetFileName} "$INSTDIR" $0
  ${If} $0 != "${FOLDER}"
    StrCpy $INSTDIR "$INSTDIR\${FOLDER}"
  ${EndIf}
  ; never touch a folder that holds something else
  ${If} ${FileExists} "$INSTDIR\*.*"
  ${AndIfNot} ${FileExists} "$INSTDIR\App\AppInfo\appinfo.ini"
    ${DirState} "$INSTDIR" $0
    ${If} $0 == 1
      MessageBox MB_OK|MB_ICONSTOP "This folder already holds other files:$\r$\n$INSTDIR" /SD IDOK
      Abort "The folder is not empty."
    ${EndIf}
  ${EndIf}
  ${If} ${FileExists} "$INSTDIR\App\VideoMenuStudio\Video Menu Studio.exe"
    again:
    ClearErrors
    FileOpen $0 "$INSTDIR\App\VideoMenuStudio\Video Menu Studio.exe" a
    ${If} ${Errors}
      MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "Video Menu Studio is running. Please close it first." /SD IDCANCEL IDRETRY again
      Abort "The app is running."
    ${EndIf}
    FileClose $0
  ${EndIf}
  RMDir /r "$INSTDIR\App"     ; the older version. Data stays
  RMDir /r "$INSTDIR\Other"
  SetOutPath "$INSTDIR"
  File /r "${SOURCE}\*"
  CreateDirectory "$INSTDIR\Data"
SectionEnd
