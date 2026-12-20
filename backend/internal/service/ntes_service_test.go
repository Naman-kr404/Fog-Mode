package service

import (
	"testing"
	"time"

	"fogmode/internal/ntes"
)

func TestRankAlternateTrainsEarliestAfterArrival(t *testing.T) {
	ist := time.FixedZone("IST", 5*3600+30*60)
	// First train arrives at 08:48 IST on Tuesday 2026-12-15
	firstArr := time.Date(2026, 12, 15, 8, 48, 0, 0, ist)

	raw := []ntes.BetweenStationTrain{
		{TrainNumber: "12610", TrainName: "CURRENT TRAIN", DepartureTime: "08:55", DaysOfRun: "DAILY"},
		{TrainNumber: "12658", TrainName: "SBC MAS MAIL", DepartureTime: "00:50", DaysOfRun: "DAILY"},
		{TrainNumber: "12028", TrainName: "SHATABDI EXP", DepartureTime: "09:15", DaysOfRun: "DAILY"},
		{TrainNumber: "12640", TrainName: "BRINDAVAN EXP", DepartureTime: "17:35", DaysOfRun: "DAILY"},
		{TrainNumber: "12291", TrainName: "WEEKLY SAT EXP", DepartureTime: "10:00", DaysOfRun: "SAT"},
		{TrainNumber: "12602", TrainName: "TIGHT EXP", DepartureTime: "08:52", DaysOfRun: "DAILY"},
	}

	opts := RankAlternateTrains(raw, "12610", firstArr, 13)
	if len(opts) != 4 {
		t.Fatalf("expected 4 ranked trains (excluding current leg 2 and non-Tue/Wed weekly), got %d: %+v", len(opts), opts)
	}

	// Earliest after 08:48 is 08:52 (4m after -> too tight for 13m transfer)
	if opts[0].TrainNumber != "12602" || opts[0].MinutesAfterArrival != 4 || opts[0].CanMakeTransfer {
		t.Fatalf("unexpected 1st option: %+v", opts[0])
	}
	// Next earliest is 09:15 (27m after -> catchable)
	if opts[1].TrainNumber != "12028" || opts[1].MinutesAfterArrival != 27 || !opts[1].CanMakeTransfer {
		t.Fatalf("unexpected 2nd option: %+v", opts[1])
	}
	// Next is 17:35 same day
	if opts[2].TrainNumber != "12640" || opts[2].IsNextDay {
		t.Fatalf("unexpected 3rd option: %+v", opts[2])
	}
	// 00:50 rolled to next day (00:50 on Dec 16)
	if opts[3].TrainNumber != "12658" || !opts[3].IsNextDay {
		t.Fatalf("expected 12658 rolled to next day, got %+v", opts[3])
	}
}
