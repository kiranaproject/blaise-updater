// blaiseupdater.window.test.pas — FTML resolution and dry-run pipeline tests
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

unit BlaiseUpdater.Window.Test;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry,
  Floria.Toolkit,
  BlaiseUpdater.Model, BlaiseUpdater.Window;

type
  TBlaiseUpdaterWindowTest = class(TTestCase)
  private
    FWindow: TBlaiseUpdaterWindow;
    FTestIniPath: string;
  protected
    procedure SetUp(); override;
    procedure TearDown(); override;
  published
    procedure TestWindowAndFTMLComponentResolution();
    procedure TestDryRunPipelineLifecycle();
  end;

implementation

procedure TBlaiseUpdaterWindowTest.SetUp();
begin
  FtApp().Initialize();
  FTestIniPath := Format('/tmp/blaise_updater_win_test_%d_%d.ini', [GetProcessID(), Random(100000)]);
  FWindow := TBlaiseUpdaterWindow.Create(FTestIniPath, False);
end;

procedure TBlaiseUpdaterWindowTest.TearDown();
begin
  if FWindow <> nil then
  begin
    FWindow.Free();
    FWindow := nil;
  end;
  if (FTestIniPath <> '') and FileExists(FTestIniPath) then
    DeleteFile(FTestIniPath);
end;

procedure TBlaiseUpdaterWindowTest.TestWindowAndFTMLComponentResolution();
var
  logCardBefore, logCardAfter: TFtWidget;
  hBefore, hAfter: Integer;
begin
  AssertNotNull('Window must be created', FWindow);
  AssertTrue('ExtendedClientArea enabled from FTML', FWindow.ExtendedClientArea);
  AssertEquals('Width from UpdaterMetrics.mjs', 900, FWindow.Width);
  AssertEquals('Height from UpdaterMetrics.mjs', 700, FWindow.Height);

  AssertNotNull('headerBar resolved', FWindow.FindWidget('headerBar'));
  AssertNotNull('statusCard resolved', FWindow.FindWidget('statusCard'));
  AssertNotNull('configCard resolved', FWindow.FindWidget('configCard'));
  AssertNotNull('logCard resolved', FWindow.FindWidget('logCard'));
  AssertNotNull('footerBar resolved', FWindow.FindWidget('footerBar'));

  AssertNotNull('txtWorkspaceDir resolved', FWindow.FindWidget('txtWorkspaceDir'));
  AssertNotNull('txtRepoUrl resolved', FWindow.FindWidget('txtRepoUrl'));
  AssertNotNull('txtBranch resolved', FWindow.FindWidget('txtBranch'));
  AssertNotNull('txtTargetRef resolved', FWindow.FindWidget('txtTargetRef'));
  AssertNotNull('txtSeedTag resolved', FWindow.FindWidget('txtSeedTag'));
  AssertNotNull('txtBinDir resolved', FWindow.FindWidget('txtBinDir'));
  AssertNotNull('chkFastDirectFirst resolved', FWindow.FindWidget('chkFastDirectFirst'));
  AssertNotNull('chkVerifyFixpoint resolved', FWindow.FindWidget('chkVerifyFixpoint'));
  AssertNotNull('chkInstallSymlinks resolved', FWindow.FindWidget('chkInstallSymlinks'));
  AssertNotNull('chkPasbuildStage resolved', FWindow.FindWidget('chkPasbuildStage'));
  AssertNotNull('pbProgress resolved', FWindow.FindWidget('pbProgress'));
  AssertNotNull('txtLog resolved', FWindow.FindWidget('txtLog'));

  AssertFalse('Abort button starts disabled', FWindow.FindWidget('btnAbort').Enabled);
  AssertTrue('Update button starts enabled', FWindow.FindWidget('btnUpdate').Enabled);

  // Verify caller-side vertical anchor expansion of ProgressLogCard
  logCardBefore := FWindow.FindWidget('logCard');
  hBefore := logCardBefore.Height;
  FWindow.SetSize(900, 860);
  logCardAfter := FWindow.FindWidget('logCard');
  hAfter := logCardAfter.Height;
  AssertTrue('logCard height expands cleanly on window resize', hAfter > hBefore + 100);
end;

procedure TBlaiseUpdaterWindowTest.TestDryRunPipelineLifecycle();
var
  pb: TFtProgressBar;
  txtLog: TFtTextArea;
  waitedMs: Integer;
begin
  FWindow.SetDryRun(True);
  FWindow.StartPipeline(False);
  AssertTrue('Pipeline marks running', FWindow.IsRunning);

  waitedMs := 0;
  while FWindow.IsRunning and (waitedMs < 5000) do
  begin
    FWindow.DrainWorkerEvents();
    Sleep(20);
    Inc(waitedMs, 20);
  end;
  FWindow.DrainWorkerEvents();

  AssertFalse('Pipeline finishes cleanly', FWindow.IsRunning);
  AssertEquals('Final phase is upCompleted', Ord(upCompleted), Ord(FWindow.CurrentPhase));

  pb := TFtProgressBar(FWindow.FindWidget('pbProgress'));
  txtLog := TFtTextArea(FWindow.FindWidget('txtLog'));
  AssertEquals('Progress bar reaches 100%', 1.0, pb.Value, 0.001);
  AssertTrue('Log captured dry-run steps', Pos('[dry-run]', txtLog.Text) > 0);
  AssertTrue('Log mentions fixpoint check', Pos('BINARY_FIXPOINT_OK', txtLog.Text) > 0);
end;

initialization
  RegisterTest(TBlaiseUpdaterWindowTest);

end.
