; "Video Menu Studio.exe": starts the program in the folder beside it and is gone again
Target amd64-unicode
SetCompress off
Name "Video Menu Studio"
OutFile "${OUT}"
Icon "${ICON}"
RequestExecutionLevel user
SilentInstall silent
AutoCloseWindow true
VIProductVersion "${VERSION4}"
VIAddVersionKey "ProductName" "Video Menu Studio"
VIAddVersionKey "FileDescription" "Video Menu Studio"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "LegalCopyright" "See the licenses folder"
!include FileFunc.nsh
Section
  ${GetParameters} $R0
  SetOutPath "$EXEDIR"
  Exec '"$EXEDIR\bin\pythonw.exe" -I "$EXEDIR\app\start.py" $R0'
SectionEnd
