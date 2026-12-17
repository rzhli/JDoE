!include "MUI2.nsh"
!include "LogicLib.nsh"

Name "QingFeng ${VERSION}"
OutFile "${OUT_FILE}"
InstallDir "$LOCALAPPDATA\Programs\QingFeng"
InstallDirRegKey HKCU "Software\QingFeng" "InstallDir"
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

Section "QingFeng Desktop" SecMain
  SetOutPath "$INSTDIR"
  File /r "${STAGE_DIR}\*.*"

  WriteRegStr HKCU "Software\QingFeng" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\QingFeng" "DisplayName" "QingFeng ${VERSION}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\QingFeng" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\QingFeng" "Publisher" "QingFeng Contributors"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\QingFeng" "URLInfoAbout" "https://jdoe.dpdns.org"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\QingFeng" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteUninstaller "$INSTDIR\Uninstall.exe"

  CreateDirectory "$SMPROGRAMS\QingFeng"
  !if ${SELF_CONTAINED} == 1
    CreateShortcut "$SMPROGRAMS\QingFeng\QingFeng.lnk" "$SYSDIR\wscript.exe" '"$INSTDIR\qingfeng.vbs"' "$INSTDIR\bin\qingfeng-desktop.exe" 0
    CreateShortcut "$DESKTOP\QingFeng.lnk" "$SYSDIR\wscript.exe" '"$INSTDIR\qingfeng.vbs"' "$INSTDIR\bin\qingfeng-desktop.exe" 0
    DetailPrint "Precompiling embedded Julia statistical engine offline (one-time setup)..."
    nsExec::ExecToLog '"$SYSDIR\cmd.exe" /c ""$INSTDIR\bin\precompile.bat""'
    Pop $0
    ${If} $0 != 0
      DetailPrint "Note: offline precompile exited with code $0; QingFeng will finish precompiling on first launch."
    ${EndIf}
  !else
    CreateShortcut "$SMPROGRAMS\QingFeng\QingFeng.lnk" "$INSTDIR\qingfeng.bat" "" "$INSTDIR\bin\qingfeng-desktop.exe" 0 SW_SHOWMINIMIZED
    CreateShortcut "$DESKTOP\QingFeng.lnk" "$INSTDIR\qingfeng.bat" "" "$INSTDIR\bin\qingfeng-desktop.exe" 0 SW_SHOWMINIMIZED
  !endif
  CreateShortcut "$SMPROGRAMS\QingFeng\Uninstall QingFeng.lnk" "$INSTDIR\Uninstall.exe"
SectionEnd

Section "Uninstall"
  Delete "$DESKTOP\QingFeng.lnk"
  RMDir /r "$SMPROGRAMS\QingFeng"
  RMDir /r "$LOCALAPPDATA\QingFeng\depot"
  RMDir "$LOCALAPPDATA\QingFeng"
  RMDir /r "$INSTDIR"
  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\QingFeng"
  DeleteRegKey HKCU "Software\QingFeng"
SectionEnd
