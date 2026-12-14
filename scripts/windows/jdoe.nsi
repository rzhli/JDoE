!include "MUI2.nsh"
!include "LogicLib.nsh"

Name "JDoE ${VERSION}"
OutFile "${OUT_FILE}"
InstallDir "$LOCALAPPDATA\Programs\JDoE"
InstallDirRegKey HKCU "Software\JDoE" "InstallDir"
RequestExecutionLevel user
Unicode True
SetCompressor lzma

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
  !if ${SELF_CONTAINED} == 1
    CreateShortcut "$SMPROGRAMS\JDoE\JDoE.lnk" "$SYSDIR\wscript.exe" '"$INSTDIR\jdoe.vbs"' "$INSTDIR\bin\jdoe-desktop.exe" 0
    CreateShortcut "$DESKTOP\JDoE.lnk" "$SYSDIR\wscript.exe" '"$INSTDIR\jdoe.vbs"' "$INSTDIR\bin\jdoe-desktop.exe" 0
    DetailPrint "Precompiling embedded Julia statistical engine offline (one-time setup)..."
    nsExec::ExecToLog '"$SYSDIR\cmd.exe" /c ""$INSTDIR\bin\precompile.bat""'
    Pop $0
    ${If} $0 != 0
      DetailPrint "Note: offline precompile exited with code $0; JDoE will finish precompiling on first launch."
    ${EndIf}
  !else
    CreateShortcut "$SMPROGRAMS\JDoE\JDoE.lnk" "$INSTDIR\jdoe.bat" "" "$INSTDIR\bin\jdoe-desktop.exe" 0 SW_SHOWMINIMIZED
    CreateShortcut "$DESKTOP\JDoE.lnk" "$INSTDIR\jdoe.bat" "" "$INSTDIR\bin\jdoe-desktop.exe" 0 SW_SHOWMINIMIZED
  !endif
  CreateShortcut "$SMPROGRAMS\JDoE\Uninstall JDoE.lnk" "$INSTDIR\Uninstall.exe"
SectionEnd

Section "Uninstall"
  Delete "$DESKTOP\JDoE.lnk"
  RMDir /r "$SMPROGRAMS\JDoE"
  RMDir /r "$LOCALAPPDATA\JDoE\depot"
  RMDir "$LOCALAPPDATA\JDoE"
  RMDir /r "$INSTDIR"
  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\JDoE"
  DeleteRegKey HKCU "Software\JDoE"
SectionEnd
