// blaise-updater.pas — entry point for Blaise Compiler GUI Bootstrapper & Updater
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

program blaise_updater;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes, SysUtils,
  Floria.Toolkit,
  BlaiseUpdater.Model, BlaiseUpdater.Worker, BlaiseUpdater.Styles, BlaiseUpdater.Window;

procedure PrintHelp();
begin
  WriteLn('blaise-updater — GUI Bootstrapper and GitHub Updater for the Blaise Compiler');
  WriteLn('Usage: blaise-updater [options]');
  WriteLn('');
  WriteLn('Options:');
  WriteLn('  -n, --dry-run      Simulate GitHub sync and bootstrap without modifying files');
  WriteLn('  -d, --dark         Launch in dark mode');
  WriteLn('  -l, --light        Launch in light mode');
  WriteLn('  -h, --help         Display this help message');
end;

var
  AppWindow: TBlaiseUpdaterWindow;
  i: Integer;
  arg: string;
  isDryRun: Boolean;
begin
  isDryRun := False;
  for i := 1 to ParamCount() do
  begin
    arg := ParamStr(i);
    if (arg = '-h') or (arg = '--help') then
    begin
      PrintHelp();
      Exit;
    end
    else if (arg = '-n') or (arg = '--dry-run') then
      isDryRun := True;
  end;

  ApplyBlaiseUpdaterStyles();
  AppWindow := TBlaiseUpdaterWindow.Create();
  try
    if isDryRun then
      AppWindow.SetDryRun(True);

    for i := 1 to ParamCount() do
    begin
      arg := ParamStr(i);
      if (arg = '-d') or (arg = '--dark') then
        AppWindow.SetDarkMode(True)
      else if (arg = '-l') or (arg = '--light') then
        AppWindow.SetDarkMode(False);
    end;

    AppWindow.Show();
    FtApp().Run();
  finally
    AppWindow.Free();
  end;
end.
