package ntes

import (
	"context"
	"os"
	"testing"
)

func TestLiveNTESFetchIfEnabled(t *testing.T) {
	if os.Getenv("NTES_LIVE_TEST") != "1" {
		t.Skip("set NTES_LIVE_TEST=1 to run live NTES fetch")
	}

	c := NewClient()
	for _, tc := range []struct {
		train string
		date  string
	}{
		{"12608", "2026-12-15"},
		{"12951", "2026-12-15"},
		{"12301", "2026-12-15"},
		{"12004", "2026-12-14"},
	} {
		d, err := c.FetchTrainRunning(context.Background(), tc.train, tc.date)
		if err != nil {
			t.Fatalf("live FetchTrainRunning(%s, %s) failed: %v", tc.train, tc.date, err)
		}
		if d.TrainName == "" || len(d.Stops) == 0 {
			t.Fatalf("expected non-empty train name and stops, got %+v", d)
		}
		t.Logf("Train: %s - %s (%d stops) | Banner: %s", d.TrainNumber, d.TrainName, len(d.Stops), d.LiveStatusBanner)
		for _, s := range d.Stops {
			t.Logf("  %s (%s) PF=%q arr=%s exp=%s arrDelay=%dm dep=%s expDep=%s depDelay=%dm",
				s.StationName, s.StationCode, s.Platform, s.ScheduledArrivalText, s.ExpectedArrivalText, s.ArrivalDelayMin, s.ScheduledDepText, s.ExpectedDepText, s.DepartureDelayMin)
		}
	}
}
