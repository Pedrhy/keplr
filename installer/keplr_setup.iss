#define AppName "Keplr"
#define AppVersion "1.1.0"
#define AppPublisher "Keplr Contributors"
#define AppURL "https://github.com/keplr-player/keplr"
#define AppExeName "keplr.exe"
#ifndef StageDir
  #define StageDir "..\dist\portable-stage"
#endif

[Setup]
AppId={{8D6B2A1E-5D9F-4C2E-A1A0-3D4F8E6B9C11}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}
AppUpdatesURL={#AppURL}
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
LicenseFile=..\LICENSE
OutputDir=..\dist
OutputBaseFilename=Keplr-Setup-win64
SetupIconFile=..\assets\icons\icon.ico
UninstallDisplayIcon={app}\{#AppExeName}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ChangesAssociations=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
Name: "registerassoc"; Description: "Register Keplr in Windows 'Open with' and Default Apps"; GroupDescription: "Windows Integration"

[Files]
; Exclude portable.flag so installed copies store user data in %APPDATA%\Keplr
Source: "{#StageDir}\*"; DestDir: "{app}"; Excludes: "portable.flag"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExeName}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Registry]
; Applications\keplr.exe ("Open with" menu)
Root: HKCU; Subkey: "Software\Classes\Applications\{#AppExeName}"; Flags: uninsdeletekey; Tasks: registerassoc
Root: HKCU; Subkey: "Software\Classes\Applications\{#AppExeName}"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "{#AppName}"; Tasks: registerassoc
Root: HKCU; Subkey: "Software\Classes\Applications\{#AppExeName}\DefaultIcon"; ValueType: string; ValueData: """{app}\{#AppExeName}"",0"; Tasks: registerassoc
Root: HKCU; Subkey: "Software\Classes\Applications\{#AppExeName}\shell\open\command"; ValueType: string; ValueData: """{app}\{#AppExeName}"" ""%1"""; Tasks: registerassoc

; ProgID Keplr.MediaFile
Root: HKCU; Subkey: "Software\Classes\Keplr.MediaFile"; Flags: uninsdeletekey; Tasks: registerassoc
Root: HKCU; Subkey: "Software\Classes\Keplr.MediaFile"; ValueType: string; ValueData: "Keplr Media File"; Tasks: registerassoc
Root: HKCU; Subkey: "Software\Classes\Keplr.MediaFile\DefaultIcon"; ValueType: string; ValueData: """{app}\{#AppExeName}"",0"; Tasks: registerassoc
Root: HKCU; Subkey: "Software\Classes\Keplr.MediaFile\shell\open\command"; ValueType: string; ValueData: """{app}\{#AppExeName}"" ""%1"""; Tasks: registerassoc

; RegisteredApplications & Capabilities for Windows Default Apps
Root: HKCU; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "{#AppName}"; ValueData: "Software\Keplr\Capabilities"; Flags: uninsdeletevalue; Tasks: registerassoc
Root: HKCU; Subkey: "Software\Keplr"; Flags: uninsdeletekey; Tasks: registerassoc
Root: HKCU; Subkey: "Software\Keplr\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "{#AppName}"; Tasks: registerassoc
Root: HKCU; Subkey: "Software\Keplr\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "Modern desktop media player powered by libmpv and Qt 6"; Tasks: registerassoc

; Supported extensions (OpenWithProgids + Capabilities\FileAssociations + Applications SupportedTypes)
#define RegisterExt(str Ext) \
  "Root: HKCU; Subkey: ""Software\Classes\" + Ext + "\OpenWithProgids""; ValueType: none; ValueName: ""Keplr.MediaFile""; Flags: uninsdeletevalue; Tasks: registerassoc" + NewLine + \
  "Root: HKCU; Subkey: ""Software\Keplr\Capabilities\FileAssociations""; ValueType: string; ValueName: """ + Ext + """; ValueData: ""Keplr.MediaFile""; Tasks: registerassoc" + NewLine + \
  "Root: HKCU; Subkey: ""Software\Classes\Applications\" + AppExeName + "\SupportedTypes""; ValueType: string; ValueName: """ + Ext + """; ValueData: """"; Tasks: registerassoc"

#emit RegisterExt(".mp4")
#emit RegisterExt(".mkv")
#emit RegisterExt(".webm")
#emit RegisterExt(".avi")
#emit RegisterExt(".mov")
#emit RegisterExt(".wmv")
#emit RegisterExt(".flv")
#emit RegisterExt(".m4v")
#emit RegisterExt(".ts")
#emit RegisterExt(".m2ts")
#emit RegisterExt(".mp3")
#emit RegisterExt(".flac")
#emit RegisterExt(".wav")
#emit RegisterExt(".ogg")
#emit RegisterExt(".opus")
#emit RegisterExt(".aac")
#emit RegisterExt(".m4a")
#emit RegisterExt(".m3u")
#emit RegisterExt(".m3u8")
#emit RegisterExt(".pls")
#emit RegisterExt(".xspf")

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(AppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
