// blaiseupdater.window.test.pas — FTML resolution and dry-run pipeline tests
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

unit BlaiseUpdater.Window.Test;

interface

uses
  Classes, SysUtils, Math, blaise.testing,
  Floria.Toolkit, Floria.Toolkit.Types,
  BlaiseUpdater.Model, BlaiseUpdater.Worker, BlaiseUpdater.Window;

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
    procedure TestTargetSwitchingUpdatesConfigAndControls();
    procedure TestDryRunPipelineLifecycle();
  end;

implementation

procedure TBlaiseUpdaterWindowTest.SetUp();
begin
  FtApp().Initialize();
  FTestIniPath := IncludeTrailingPathDelimiter(GetTempDir()) +
    Format('blaise_updater_win_test_%d_%d.ini', [GetCurrentPid(), Random(100000)]);
  FWindow := TBlaiseUpdaterWindow.Create(FTestIniPath, False);
end;

procedure TBlaiseUpdaterWindowTest.TearDown();
begin
  FWindow := nil;
  if (FTestIniPath <> '') and FileExists(FTestIniPath) then
    DeleteFile(FTestIniPath);
end;

procedure TBlaiseUpdaterWindowTest.TestWindowAndFTMLComponentResolution();
var
  logCardBefore, logCardAfter: TFtWidget;
  hBefore, hAfter: Int32;
begin
  AssertNotNull('Window must be created', FWindow);
  AssertTrue('ExtendedClientArea enabled from FTML', FWindow.ExtendedClientArea);
  AssertEquals('Width from UpdaterMetrics.mjs', 900, FWindow.Width);
  AssertEquals('Height from UpdaterMetrics.mjs', 760, FWindow.Height);

  AssertNotNull('headerBar resolved', FWindow.FindWidget('headerBar'));
  AssertNotNull('targetBar resolved', FWindow.FindWidget('targetBar'));
  AssertNotNull('segTarget resolved', FWindow.FindWidget('segTarget'));
  AssertNotNull('chkIncludeBlaise resolved', FWindow.FindWidget('chkIncludeBlaise'));
  AssertNotNull('chkIncludeBlaiseUI resolved', FWindow.FindWidget('chkIncludeBlaiseUI'));
  AssertNotNull('chkIncludeHexagram resolved', FWindow.FindWidget('chkIncludeHexagram'));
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
  FWindow.SetSize(900, 920);
  logCardAfter := FWindow.FindWidget('logCard');
  hAfter := logCardAfter.Height;
  AssertTrue('logCard height expands cleanly on window resize', hAfter > hBefore + 100);
end;

procedure TBlaiseUpdaterWindowTest.TestTargetSwitchingUpdatesConfigAndControls();
var
  txtWs, txtSeed, txtBin: TFtTextInput;
  chk1: TFtCheckBox;
  seg: TFtSegmentedControl;
  hit: TFtWidget;
  clickX, clickY: Int32;
begin
  txtWs := TFtTextInput(FWindow.FindWidget('txtWorkspaceDir'));
  txtSeed := TFtTextInput(FWindow.FindWidget('txtSeedTag'));
  txtBin := TFtTextInput(FWindow.FindWidget('txtBinDir'));
  chk1 := TFtCheckBox(FWindow.FindWidget('chkFastDirectFirst'));
  seg := TFtSegmentedControl(FWindow.FindWidget('segTarget'));

  AssertEquals('Starts on Blaise target', Ord(utBlaise), Ord(FWindow.ActiveTarget));
  AssertTrue('Seed tag visible on Blaise', txtSeed.Visible);
  AssertTrue('Bin dir visible on Blaise', txtBin.Visible);

  // Real mouse click directly on segTarget + HitTest on visible targetBar
  clickX := seg.X + (seg.Width div 2);
  clickY := seg.Y + (seg.Height div 2);
  hit := FWindow.FindWidget('targetBar').HitTest(clickX, clickY);
  AssertNotNull('targetBar.HitTest returns widget at segTarget center (' +
    IntToStr(seg.X) + ',' + IntToStr(seg.Y) + ' ' + IntToStr(seg.Width) + 'x' + IntToStr(seg.Height) +
    ' click=' + IntToStr(clickX) + ',' + IntToStr(clickY) + ')', hit);
  AssertTrue('HitTest hits segTarget (got ' + hit.GetElementType() + ')', hit = seg);
  hit.MouseDown(clickX, clickY, 1);
  hit.MouseUp(clickX, clickY, 1);
  AssertEquals('Mouse click switches segTarget.SelectedIndex to 1', 1, seg.SelectedIndex);
  AssertEquals('Mouse click switches ActiveTarget to BlaiseUI', Ord(utBlaiseUI), Ord(FWindow.ActiveTarget));

  // Simulated timer/resize host sync like FTML resize
  FWindow.SyncProperties();
  AssertEquals('segTarget stays 1 after SyncProperties', 1, seg.SelectedIndex);
  AssertEquals('ActiveTarget stays BlaiseUI after SyncProperties', Ord(utBlaiseUI), Ord(FWindow.ActiveTarget));

  FWindow.SelectTarget(utBlaiseUI);
  AssertEquals('Switches to BlaiseUI', Ord(utBlaiseUI), Ord(FWindow.ActiveTarget));
  AssertFalse('Seed tag hidden on BlaiseUI', txtSeed.Visible);
  AssertFalse('Bin dir hidden on BlaiseUI', txtBin.Visible);
  AssertTrue('Workspace updated to BlaiseUI default', Pos('BlaiseUI', txtWs.Text) >= 0);
  chk1.Checked := True;

  FWindow.SelectTarget(utHexagram);
  AssertEquals('Switches to Hexagram', Ord(utHexagram), Ord(FWindow.ActiveTarget));
  AssertFalse('Seed tag hidden on Hexagram', txtSeed.Visible);
  AssertTrue('Bin dir visible on Hexagram', txtBin.Visible);
  AssertTrue('Workspace updated to Hexagram default', Pos('hexagram', LowerCase(txtWs.Text)) >= 0);
  AssertTrue('BlaiseUI RunTests edit saved when switching away', FWindow.Config.BlaiseUI.RunTests);

  FWindow.SelectTarget(utBlaise);
  AssertEquals('Returns to Blaise', Ord(utBlaise), Ord(FWindow.ActiveTarget));
  AssertTrue('Seed tag visible again', txtSeed.Visible);
end;

procedure TBlaiseUpdaterWindowTest.TestDryRunPipelineLifecycle();
var
  pb: TFtProgressBar;
  txtLog: TFtTextArea;
  waitedMs: Int32;
begin
  FWindow.SetDryRun(True);
  FWindow.StartPipeline(False);
  AssertTrue('Pipeline marks running', FWindow.IsRunning);

  waitedMs := 0;
  while FWindow.IsRunning and (waitedMs < 5000) do
  begin
    FWindow.DrainWorkerEvents();
    FtSleep(20);
    Inc(waitedMs, 20);
  end;
  FWindow.DrainWorkerEvents();

  AssertFalse('Pipeline finishes cleanly', FWindow.IsRunning);
  AssertEquals('Final phase is upCompleted', Ord(upCompleted), Ord(FWindow.CurrentPhase));

  pb := TFtProgressBar(FWindow.FindWidget('pbProgress'));
  txtLog := TFtTextArea(FWindow.FindWidget('txtLog'));
  AssertEquals('Progress bar reaches 100%', 1.0, pb.Value, 0.001);
  AssertTrue('Log captured dry-run steps', Pos('[dry-run]', txtLog.Text) >= 0);
  AssertTrue('Log mentions fixpoint check', Pos('BINARY_FIXPOINT_OK', txtLog.Text) >= 0);
  AssertTrue('Log mentions BlaiseUI target', Pos('[BlaiseUI]', txtLog.Text) >= 0);
  AssertTrue('Log mentions Hexagram target', Pos('[Hexagram]', txtLog.Text) >= 0);
end;

initialization
  RegisterTest(TBlaiseUpdaterWindowTest);

end.
