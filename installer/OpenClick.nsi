; Per-user installer: no administrator rights needed. Build: ./build.sh (passes VERSION)
Unicode true
!include "MUI2.nsh"
!define UNINSTALL "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenClick"

Name "OpenClick"
OutFile "..\dist\OpenClick-Setup-${VERSION}.exe"
; Shown under the file's Properties > Details.
VIProductVersion "${VERSION}.0"
VIAddVersionKey "ProductName" "OpenClick"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "FileDescription" "OpenClick installer"
VIAddVersionKey "LegalCopyright" "A. Niraj Kumar"
InstallDir "$LOCALAPPDATA\Programs\OpenClick"
RequestExecutionLevel user
SetCompressor /SOLID lzma
!define MUI_ICON "..\src\OpenClick\app.ico"
!define MUI_UNICON "..\src\OpenClick\app.ico"
!define MUI_FINISHPAGE_RUN "$INSTDIR\OpenClick.exe"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Section
  nsExec::Exec 'taskkill /F /IM OpenClick.exe'  ; updating over a running copy
  SetOutPath "$INSTDIR"
  File /r "..\publish\*.*"
  File "..\LICENSE"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$SMPROGRAMS\OpenClick.lnk" "$INSTDIR\OpenClick.exe"
  CreateShortcut "$DESKTOP\OpenClick.lnk" "$INSTDIR\OpenClick.exe"
  WriteRegStr HKCU "${UNINSTALL}" "DisplayName" "OpenClick"
  WriteRegStr HKCU "${UNINSTALL}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${UNINSTALL}" "DisplayIcon" "$INSTDIR\OpenClick.exe"
  WriteRegStr HKCU "${UNINSTALL}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKCU "${UNINSTALL}" "Publisher" "A. Niraj Kumar"
SectionEnd

Section "Uninstall"
  nsExec::Exec 'taskkill /F /IM OpenClick.exe'
  RMDir /r "$INSTDIR"
  ; Kept unless asked: removing the old version before a new one must not lose your setup.
  MessageBox MB_YESNO|MB_DEFBUTTON2 "Also delete your OpenClick settings and saved API keys?$\n$\nChoose No if you are installing a newer version." /SD IDNO IDNO keep
  RMDir /r "$APPDATA\OpenClick"
  keep:
  Delete "$SMPROGRAMS\OpenClick.lnk"
  Delete "$DESKTOP\OpenClick.lnk"
  DeleteRegKey HKCU "${UNINSTALL}"
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "OpenClick"
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run" "OpenClick"
SectionEnd
