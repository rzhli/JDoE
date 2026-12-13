!include "MUI2.nsh"

Name "JDoE ${VERSION}"
OutFile "${OUT_FILE}"
InstallDir "$LOCALAPPDATA\Programs\JDoE"
InstallDirRegKey HKCU "Software\JDoE" "InstallDir"
RequestExecutionLevel user
Unicode True

!define MUI_ABORTWARNING
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "..\..\LICENSE"
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "English"
!insertmacro MUI_LANGUAGE "SimpChinese"

Section "JDoE Desktop" SecMain
  SetOutPath "$INSTDIR"
  File /r "${STAGE_DIR}\*.*"

  WriteRegStr HKCU "Software\JDoE" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\JDoE" "DisplayName" "JDoE ${VERSION}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\JDoE" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\JDoE" "Publisher" "JDoE Contributors"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\JDoE" "URLInfoAbout" "https://jdoe.dpdns.org"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\JDoE" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteUninstaller "$INSTDIR\Uninstall.exe"

  CreateDirectory "$SMPROGRAMS\JDoE"
  CreateShortcut "$SMPROGRAMS\JDoE\JDoE.lnk" "$INSTDIR\jdoe.bat" "" "$INSTDIR\bin\jdoe-desktop.exe" 0 SW_SHOWMINIMIZED
  CreateShortcut "$SMPROGRAMS\JDoE\Uninstall JDoE.lnk" "$INSTDIR\Uninstall.exe"
  CreateShortcut "$DESKTOP\JDoE.lnk" "$INSTDIR\jdoe.bat" "" "$INSTDIR\bin\jdoe-desktop.exe" 0 SW_SHOWMINIMIZED
SectionEnd

Section "Uninstall"
  Delete "$DESKTOP\JDoE.lnk"
  RMDir /r "$SMPROGRAMS\JDoE"
  RMDir /r "$INSTDIR"
  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\JDoE"
  DeleteRegKey HKCU "Software\JDoE"
SectionEnd
