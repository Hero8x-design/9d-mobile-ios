// Copyright 2026 9D Mobile. Licensed under GPLv3 like the rest of 9D Remote.

//go:build ts_omit_logtail

package ninelink

import (
	"encoding/json"
	"testing"
)

// Run with: go test -tags ts_omit_logtail .
// Asserts the build used for the AAR has log upload compiled out.
func TestLogtailCompiledOut(t *testing.T) {
	setupProcess()
	var bi buildInfoJSON
	if err := json.Unmarshal([]byte(BuildInfo()), &bi); err != nil {
		t.Fatal(err)
	}
	if bi.LogTailCompiledIn {
		t.Fatal("logtail compiled in; build with -tags ts_omit_logtail")
	}
	if !bi.NoLogsNoSupport {
		t.Fatal("TS_NO_LOGS_NO_SUPPORT not set by setupProcess")
	}
}
