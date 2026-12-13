// TestRunner.pas — console test runner for blaise-updater
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

program TestRunner;

uses
  Classes, SysUtils,
  blaise.testing, blaise.testing.runner.text,
  BlaiseUpdater.Model.Test,
  BlaiseUpdater.Window.Test;

begin
  Halt(RunAll());
end.
