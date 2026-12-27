#ifndef Version
#define Version "1.1.0"
#endif

[Setup]
VersionInfoVersion={#Version}.2
AppName=Noct
AppVersion={#Version}
DefaultDirName={localappdata}\Programs\Noct
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=..\..\client\assets\icons\app.ico
UninstallDisplayIcon={app}\noct.exe
OutputDir=..\..\dist
OutputBaseFilename=Noct-Windows-x64-Setup
Compression=lzma2
SolidCompression=yes

[Files]
Source: "..\..\client\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autoprograms}\Noct"; Filename: "{app}\noct.exe"
