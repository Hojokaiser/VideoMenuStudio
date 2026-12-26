; VideoMenuStudioPortable.exe: starts the app so that it keeps everything in the Data folder
Target amd64-unicode
SetCompressor lzma
!include FileFunc.nsh
Name "Video Menu Studio Portable"
OutFile "${OUT}"
Icon "${ICON}"
RequestExecutionLevel user
SilentInstall silent
VIProductVersion "${VERSION4}"
VIAddVersionKey "ProductName" "Video Menu Studio Portable"
VIAddVersionKey "FileDescription" "Video Menu Studio Portable"
VIAddVersionKey "FileVersion" "${VERSION4}"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "LegalCopyright" ""
Section
  CreateDirectory "$EXEDIR\Data"
  System::Call 'Kernel32::SetEnvironmentVariableW(w "VIDEO_MENU_STUDIO_DATA", w "$EXEDIR\Data") i .r0'
  ${GetParameters} $1
  SetOutPath "$EXEDIR\App\VideoMenuStudio"
  ClearErrors
  Exec '"$EXEDIR\App\VideoMenuStudio\Video Menu Studio.exe" $1'
  IfErrors 0 +2
    MessageBox MB_OK|MB_ICONSTOP "Video Menu Studio could not be started. Please install it again."
SectionEnd
