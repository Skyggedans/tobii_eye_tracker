Unicode true

!include "MUI2.nsh"

!ifndef APP_VERSION
  !define APP_VERSION "0.0.0"
!endif
!ifndef DIST_DIR
  !define DIST_DIR "..\..\dist\windows"
!endif
!ifndef OUTFILE
  !define OUTFILE "..\..\dist\Tobii-Hub-${APP_VERSION}-setup.exe"
!endif

Name "Tobii Hub"
OutFile "${OUTFILE}"
InstallDir "$PROGRAMFILES64\Tobii Hub"
InstallDirRegKey HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\io.github.skyggedans.TobiiHub" "InstallLocation"
RequestExecutionLevel admin
SetCompressor /SOLID lzma

VIProductVersion "${APP_VERSION}.0"
VIAddVersionKey "ProductName" "Tobii Hub"
VIAddVersionKey "FileDescription" "Tobii Hub"
VIAddVersionKey "FileVersion" "${APP_VERSION}"
VIAddVersionKey "LegalCopyright" "MIT; the Tobii eye mark is a trademark of Tobii AB"

!define MUI_ICON "..\icons\tobii-hub.ico"
!define MUI_UNICON "..\icons\tobii-hub.ico"
!define MUI_ABORTWARNING

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "..\..\LICENSE"
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "English"

Section "Tobii Hub" SecMain
  SectionIn RO
  SetOutPath "$INSTDIR"
  File /r "${DIST_DIR}\*.*"
  CreateDirectory "$SMPROGRAMS\Tobii Hub"
  CreateShortCut "$SMPROGRAMS\Tobii Hub\Tobii Hub.lnk" "$INSTDIR\tobii-hub.exe"
  CreateShortCut "$SMPROGRAMS\Tobii Hub\Uninstall.lnk" "$INSTDIR\uninstall.exe"
  WriteUninstaller "$INSTDIR\uninstall.exe"

  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\io.github.skyggedans.TobiiHub" "DisplayName" "Tobii Hub"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\io.github.skyggedans.TobiiHub" "DisplayVersion" "${APP_VERSION}"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\io.github.skyggedans.TobiiHub" "Publisher" "Skyggedans"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\io.github.skyggedans.TobiiHub" "DisplayIcon" "$INSTDIR\tobii-hub.exe"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\io.github.skyggedans.TobiiHub" "InstallLocation" "$INSTDIR"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\io.github.skyggedans.TobiiHub" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegDWORD HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\io.github.skyggedans.TobiiHub" "NoModify" 1
  WriteRegDWORD HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\io.github.skyggedans.TobiiHub" "NoRepair" 1
SectionEnd

Section "Desktop shortcut" SecDesktop
  CreateShortCut "$DESKTOP\Tobii Hub.lnk" "$INSTDIR\tobii-hub.exe"
SectionEnd

Function .onInit
  ; Optional: the desktop shortcut starts unticked.
  SectionSetFlags ${SecDesktop} 0
FunctionEnd

!insertmacro MUI_FUNCTION_DESCRIPTION_BEGIN
  !insertmacro MUI_DESCRIPTION_TEXT ${SecMain} "The Tobii Hub application and its Flutter runtime."
  !insertmacro MUI_DESCRIPTION_TEXT ${SecDesktop} "Add a shortcut to the desktop."
!insertmacro MUI_FUNCTION_DESCRIPTION_END

Section "Uninstall"
  Delete "$SMPROGRAMS\Tobii Hub\Tobii Hub.lnk"
  Delete "$SMPROGRAMS\Tobii Hub\Uninstall.lnk"
  RMDir "$SMPROGRAMS\Tobii Hub"
  Delete "$DESKTOP\Tobii Hub.lnk"
  DeleteRegKey HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\io.github.skyggedans.TobiiHub"
  RMDir /r "$INSTDIR"
SectionEnd
