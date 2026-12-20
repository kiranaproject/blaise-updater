// blaiseupdater.model.test.pas — unit tests for blaise-updater parsers and config
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

unit BlaiseUpdater.Model.Test;

interface

  uses
  Classes, SysUtils, Math, blaise.testing, IO.Files,
  Floria.Toolkit.Types,
  BlaiseUpdater.Model, BlaiseUpdater.Worker;

type
  TBlaiseUpdaterModelTest = class(TTestCase)
  published
    procedure TestDefaultAndIniRoundTrip();
    procedure TestConfigValidation();
    procedure TestParseGitHubReleaseJson();
    procedure TestParseGitLsRemoteSha();
    procedure TestParseBootstrapAndInstalledLines();
    procedure TestSelfContainedCfgAndPlatform();
    procedure TestInspectMissingAndExistingWorkspace();
    procedure TestReadProjectXmlAndInspectMultiTargets();
  end;

implementation

procedure TBlaiseUpdaterModelTest.TestDefaultAndIniRoundTrip();
var
  tmpIni: string;
  cfg, loaded: TUpdaterConfig;
begin
  tmpIni := IncludeTrailingPathDelimiter(GetTempDir()) +
    Format('blaise_updater_test_%d_%d.ini', [GetCurrentPid(), Random(100000)]);
  try
    cfg := DefaultUpdaterConfig();
    cfg.WorkspaceDir := '/tmp/blaise_ws_test';
    cfg.RepoUrl := 'https://github.com/example/blaise.git';
    cfg.Branch := 'develop';
    cfg.TargetRef := 'deadbeef';
    cfg.SeedReleaseTag := 'v0.16.2';
    cfg.LastBuiltSha := 'faaf9818';
    cfg.FastDirectFirst := False;
    cfg.VerifyFixpoint := False;
    cfg.InstallSymlinks := False;
    cfg.PasbuildBuildCompiler := False;
    cfg.BlaiseEnabled := False;

    cfg.BlaiseUI.Enabled := True;
    cfg.BlaiseUI.WorkspaceDir := '/tmp/blaiseui_ws_test';
    cfg.BlaiseUI.RepoUrl := 'https://github.com/example/BlaiseUI.git';
    cfg.BlaiseUI.Branch := 'next';
    cfg.BlaiseUI.TargetRef := 'v0.2';
    cfg.BlaiseUI.LastBuiltSha := '11112222';
    cfg.BlaiseUI.RunTests := True;
    cfg.BlaiseUI.NoIncremental := True;

    cfg.Hexagram.Enabled := False;
    cfg.Hexagram.WorkspaceDir := '/tmp/hexagram_ws_test';
    cfg.Hexagram.RepoUrl := 'https://github.com/example/hexagram.git';
    cfg.Hexagram.Branch := 'main';
    cfg.Hexagram.TargetRef := 'abc999';
    cfg.Hexagram.LastBuiltSha := '33334444';
    cfg.Hexagram.RunTests := True;
    cfg.Hexagram.NoIncremental := True;
    cfg.Hexagram.InstallSymlinks := False;

    SaveUpdaterConfig(cfg, tmpIni);
    loaded := LoadUpdaterConfig(tmpIni);

    AssertEquals('WorkspaceDir preserved', cfg.WorkspaceDir, loaded.WorkspaceDir);
    AssertEquals('RepoUrl preserved', cfg.RepoUrl, loaded.RepoUrl);
    AssertEquals('Branch preserved', cfg.Branch, loaded.Branch);
    AssertEquals('TargetRef preserved', cfg.TargetRef, loaded.TargetRef);
    AssertEquals('SeedReleaseTag preserved', cfg.SeedReleaseTag, loaded.SeedReleaseTag);
    AssertEquals('LastBuiltSha preserved', cfg.LastBuiltSha, loaded.LastBuiltSha);
    AssertFalse('BlaiseEnabled preserved', loaded.BlaiseEnabled);
    AssertFalse('FastDirectFirst preserved', loaded.FastDirectFirst);
    AssertFalse('VerifyFixpoint preserved', loaded.VerifyFixpoint);
    AssertFalse('InstallSymlinks preserved', loaded.InstallSymlinks);
    AssertFalse('PasbuildBuildCompiler preserved', loaded.PasbuildBuildCompiler);

    AssertTrue('BlaiseUI.Enabled preserved', loaded.BlaiseUI.Enabled);
    AssertEquals('BlaiseUI.WorkspaceDir preserved', cfg.BlaiseUI.WorkspaceDir, loaded.BlaiseUI.WorkspaceDir);
    AssertEquals('BlaiseUI.RepoUrl preserved', cfg.BlaiseUI.RepoUrl, loaded.BlaiseUI.RepoUrl);
    AssertEquals('BlaiseUI.Branch preserved', cfg.BlaiseUI.Branch, loaded.BlaiseUI.Branch);
    AssertEquals('BlaiseUI.TargetRef preserved', cfg.BlaiseUI.TargetRef, loaded.BlaiseUI.TargetRef);
    AssertEquals('BlaiseUI.LastBuiltSha preserved', cfg.BlaiseUI.LastBuiltSha, loaded.BlaiseUI.LastBuiltSha);
    AssertTrue('BlaiseUI.RunTests preserved', loaded.BlaiseUI.RunTests);
    AssertTrue('BlaiseUI.NoIncremental preserved', loaded.BlaiseUI.NoIncremental);

    AssertFalse('Hexagram.Enabled preserved', loaded.Hexagram.Enabled);
    AssertEquals('Hexagram.WorkspaceDir preserved', cfg.Hexagram.WorkspaceDir, loaded.Hexagram.WorkspaceDir);
    AssertEquals('Hexagram.RepoUrl preserved', cfg.Hexagram.RepoUrl, loaded.Hexagram.RepoUrl);
    AssertEquals('Hexagram.Branch preserved', cfg.Hexagram.Branch, loaded.Hexagram.Branch);
    AssertEquals('Hexagram.TargetRef preserved', cfg.Hexagram.TargetRef, loaded.Hexagram.TargetRef);
    AssertEquals('Hexagram.LastBuiltSha preserved', cfg.Hexagram.LastBuiltSha, loaded.Hexagram.LastBuiltSha);
    AssertTrue('Hexagram.RunTests preserved', loaded.Hexagram.RunTests);
    AssertTrue('Hexagram.NoIncremental preserved', loaded.Hexagram.NoIncremental);
    AssertFalse('Hexagram.InstallSymlinks preserved', loaded.Hexagram.InstallSymlinks);
  finally
    if FileExists(tmpIni) then
      DeleteFile(tmpIni);
  end;
end;

procedure TBlaiseUpdaterModelTest.TestConfigValidation();
var
  cfg: TUpdaterConfig;
  err: string;
begin
  cfg := DefaultUpdaterConfig();
  AssertTrue('Default config is valid', ValidateUpdaterConfig(cfg, err));

  cfg.WorkspaceDir := '';
  AssertFalse('Empty workspace fails', ValidateUpdaterConfig(cfg, err));
  AssertTrue('Error message returned', err <> '');

  cfg := DefaultUpdaterConfig();
  cfg.Branch := '';
  AssertFalse('Empty branch fails', ValidateUpdaterConfig(cfg, err));

  cfg := DefaultUpdaterConfig();
  cfg.BinInstallDir := '';
  cfg.InstallSymlinks := True;
  AssertFalse('Empty bin dir fails when symlinks enabled', ValidateUpdaterConfig(cfg, err));

  cfg.InstallSymlinks := False;
  cfg.Hexagram.InstallSymlinks := False;
  AssertTrue('Empty bin dir allowed when symlinks disabled', ValidateUpdaterConfig(cfg, err));

  cfg := DefaultUpdaterConfig();
  cfg.BlaiseEnabled := False;
  cfg.BlaiseUI.Enabled := False;
  cfg.Hexagram.Enabled := False;
  AssertFalse('No targets enabled fails', ValidateUpdaterConfig(cfg, err));

  cfg := DefaultUpdaterConfig();
  cfg.BlaiseEnabled := False;
  cfg.WorkspaceDir := '';
  cfg.BlaiseUI.Enabled := True;
  cfg.Hexagram.Enabled := False;
  AssertTrue('Disabled Blaise empty workspace ignored when BlaiseUI enabled', ValidateUpdaterConfig(cfg, err));

  cfg.Hexagram.Enabled := True;
  cfg.Hexagram.InstallSymlinks := True;
  cfg.BinInstallDir := '';
  AssertFalse('Hexagram symlinks still requires BinInstallDir', ValidateUpdaterConfig(cfg, err));
end;

procedure TBlaiseUpdaterModelTest.TestParseGitHubReleaseJson();
const
  SampleJson =
    '{' +
    '  "tag_name": "v0.16.2",' +
    '  "published_at": "2026-12-04T11:32:00Z",' +
    '  "assets": [' +
    '    { "name": "blaise-v0.16.2-macos-arm64.tar.gz", "browser_download_url": "https://example.com/mac.tar.gz" },' +
    '    { "name": "blaise-v0.16.2-linux-x86_64.tar.gz", "browser_download_url": "https://example.com/linux64.tar.gz" }' +
    '  ]' +
    '}';
var
  rel: TRemoteReleaseInfo;
begin
  rel := ParseGitHubReleaseJson(SampleJson, 'linux-x86_64');
  AssertTrue('Sample GitHub JSON parses cleanly', rel.Valid);
  AssertEquals('TagName extracted', 'v0.16.2', rel.TagName);
  AssertEquals('PublishedAt extracted', '2026-12-04T11:32:00Z', rel.PublishedAt);
  AssertEquals('Exact architecture asset URL selected', 'https://example.com/linux64.tar.gz', rel.TarballUrl);

  rel := ParseGitHubReleaseJson('{"message":"API rate limit exceeded"}', 'linux-x86_64');
  AssertFalse('Rate limit JSON is marked invalid', rel.Valid);
  AssertTrue('Error preserves API message', Pos('rate limit', rel.ErrorMessage) >= 0);
end;

procedure TBlaiseUpdaterModelTest.TestParseGitLsRemoteSha();
const
  LsOut =
    '1111111111111111111111111111111111111111' + #9 + 'HEAD' + LineEnding +
    'a25a5fce99999999999999999999999999999999' + #9 + 'refs/heads/master' + LineEnding +
    '2222222222222222222222222222222222222222' + #9 + 'refs/heads/next' + LineEnding;
begin
  AssertEquals('Matches exact branch ref', 'a25a5fce99999999999999999999999999999999',
    ParseGitLsRemoteSha(LsOut, 'master'));
  AssertEquals('Matches alternate branch ref', '2222222222222222222222222222222222222222',
    ParseGitLsRemoteSha(LsOut, 'next'));
  AssertEquals('Empty on empty output', '', ParseGitLsRemoteSha('', 'master'));
end;

procedure TBlaiseUpdaterModelTest.TestParseBootstrapAndInstalledLines();
var
  idx, tot: Int32;
  desc, binPath, ver: string;
begin
  AssertTrue('Parses rolling bootstrap step line',
    ParseBootstrapProgressLine('[7/24] a25a5fce  release: v0.16.2', idx, tot, desc));
  AssertEquals('Step index', 7, idx);
  AssertEquals('Step total', 24, tot);
  AssertEquals('Step desc', 'a25a5fce  release: v0.16.2', desc);

  AssertFalse('Ignores non-progress lines',
    ParseBootstrapProgressLine('Rolling bootstrap starting...', idx, tot, desc));

  AssertTrue('Parses Installed line',
    ParseRollingInstalledLine('Installed: /home/afumi/blaise/files/releases/v0.16.2-pre/blaise  [version 0.16.2]',
      binPath, ver));
  AssertEquals('Installed binary path', '/home/afumi/blaise/files/releases/v0.16.2-pre/blaise', binPath);
  AssertEquals('Installed version', '0.16.2', ver);
end;

procedure TBlaiseUpdaterModelTest.TestSelfContainedCfgAndPlatform();
var
  cfgText, tmpDir, fileA, fileB, fileC: string;
  sz: Int64;
begin
  cfgText := BuildSelfContainedCfgContent();
  AssertTrue('Includes relative rtl-src', Pos('rtl-src=../../compiler/src/main/pascal', cfgText) >= 0);
  AssertTrue('Includes relative unit-path', Pos('unit-path=../../stdlib/src/main/pascal', cfgText) >= 0);
  AssertTrue('Platform suffix starts with linux-', Pos('linux-', DetectHostPlatformSuffix()) = 0);
  AssertEquals('Repo API derivation works', 'https://api.github.com/repos/graemeg/blaise/releases/latest',
    DeriveGitHubApiLatestReleaseUrl('https://github.com/graemeg/blaise.git'));
  AssertEquals('PreRelease dir normalizes snapshot', 'v0.16.2-pre', ComputePreReleaseDirName('0.16.2-SNAPSHOT'));
  AssertEquals('PreRelease dir normalizes release', 'v0.17.0-pre', ComputePreReleaseDirName('0.17.0'));

  tmpDir := IncludeTrailingPathDelimiter(GetTempDir()) + Format('bu_cmp_test_%d', [GetCurrentPid()]);
  ForceDirectories(tmpDir);
  fileA := tmpDir + '/a.bin';
  fileB := tmpDir + '/b.bin';
  fileC := tmpDir + '/c.bin';
  try
    FtWriteTextFile(fileA, 'identical-payload-1234' + LineEnding);
    FtWriteTextFile(fileB, 'identical-payload-1234' + LineEnding);
    FtWriteTextFile(fileC, 'different-payload-9999' + LineEnding);

    AssertTrue('Identical files pass byte compare', CompareFilesByteIdentical(fileA, fileB, sz));
    AssertTrue('Byte size reported > 0', sz > 0);
    AssertFalse('Different files fail byte compare', CompareFilesByteIdentical(fileA, fileC, sz));
  finally
    DeleteDirectoryRecursive(tmpDir);
  end;
  AssertFalse('Recursive delete removes temp dir', DirectoryExists(tmpDir));
end;

procedure TBlaiseUpdaterModelTest.TestInspectMissingAndExistingWorkspace();
var
  cfg: TUpdaterConfig;
  st: TLocalBlaiseStatus;
begin
  cfg := DefaultUpdaterConfig();
  cfg.WorkspaceDir := '/tmp/nonexistent_blaise_ws_999999';
  st := InspectLocalStatus(cfg);
  AssertFalse('Missing workspace reported cleanly', st.WorkspaceExists);
  AssertFalse('Missing git repo reported cleanly', st.IsGitRepo);
  AssertEquals('No active binary in missing dir', '', st.ActiveBinaryPath);
end;

procedure TBlaiseUpdaterModelTest.TestReadProjectXmlAndInspectMultiTargets();
var
  tmpRoot, buiDir, hexDir, appDir, cliDir: string;
  cfg: TUpdaterConfig;
  allSt: TAllTargetStatus;
begin
  tmpRoot := IncludeTrailingPathDelimiter(GetTempDir()) + Format('bu_multi_test_%d', [GetCurrentPid()]);
  buiDir := tmpRoot + '/BlaiseUI';
  hexDir := tmpRoot + '/hexagram';
  appDir := hexDir + '/app/target';
  cliDir := hexDir + '/cli/target';
  ForceDirectories(buiDir);
  ForceDirectories(appDir);
  ForceDirectories(cliDir);
  try
    FtWriteTextFile(buiDir + '/project.xml',
      '<?xml version="1.0"?>' + LineEnding +
      '<project>' + LineEnding +
      '  <name>blaiseui</name>' + LineEnding +
      '  <version>0.2.0-SNAPSHOT</version>' + LineEnding +
      '</project>' + LineEnding);
    FtWriteTextFile(hexDir + '/project.xml',
      '<?xml version="1.0"?>' + LineEnding +
      '<project>' + LineEnding +
      '  <name>hexagram</name>' + LineEnding +
      '  <version>0.2.0-SNAPSHOT</version>' + LineEnding +
      '  <dependencies><dependency><version>9.9.9</version></dependency></dependencies>' + LineEnding +
      '</project>' + LineEnding);
    FtWriteTextFile(appDir + '/hexagram', '#!/bin/sh' + LineEnding);
    SetPermissions(appDir + '/hexagram', $1ED);
    FtWriteTextFile(cliDir + '/hexagram-cli', '#!/bin/sh' + LineEnding);
    SetPermissions(cliDir + '/hexagram-cli', $1ED);

    AssertEquals('Reads BlaiseUI version', '0.2.0-SNAPSHOT', ReadProjectXmlVersion(buiDir));
    AssertEquals('Reads Hexagram root version', '0.2.0-SNAPSHOT', ReadProjectXmlVersion(hexDir));

    cfg := DefaultUpdaterConfig();
    cfg.WorkspaceDir := '/tmp/nonexistent_blaise_ws_999999';
    cfg.BlaiseUI.WorkspaceDir := buiDir;
    cfg.Hexagram.WorkspaceDir := hexDir;
    allSt := InspectAllTargetsStatus(cfg);

    AssertTrue('BlaiseUI dir exists', allSt.Items[Ord(utBlaiseUI)].WorkspaceExists);
    AssertEquals('BlaiseUI project version inspected', '0.2.0-SNAPSHOT', allSt.Items[Ord(utBlaiseUI)].ProjectVersion);
    AssertTrue('Hexagram dir exists', allSt.Items[Ord(utHexagram)].WorkspaceExists);
    AssertEquals('Hexagram active binary detected', appDir + '/hexagram', allSt.Items[Ord(utHexagram)].ActiveBinaryPath);
    AssertTrue('Hexagram notes cli', Pos('+ cli', allSt.Items[Ord(utHexagram)].ActiveBinaryVersion) >= 0);
  finally
    DeleteDirectoryRecursive(tmpRoot);
  end;
end;

initialization
  RegisterTest(TBlaiseUpdaterModelTest);

end.
