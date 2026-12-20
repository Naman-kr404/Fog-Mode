package ntes

import (
	"context"
	"os"
	"testing"
)

const sampleTBSHTML = `
<html><body>
<table>
  <tr class="w3-round train-row" data-train-type="MEX" data-days="DAILY">
    <td colspan="3">
      <span><b>12608</b>&nbsp;&nbsp;LALBAGH SF EXP</span><br>
      <span>Daily | Mail Express</span>
      <div><img src="images/calendar_black.png"/></div>
      <div style="display:flex;">
        <span><b>08:40</b><br>Jolarpettai Jn<br>JTJ</span>
        <div>--03:40 Hrs.--<br>&nbsp;CC,2S,GEN,PWD&nbsp;</div>
        <span><b>12:20</b><br>Puratchi Thalaivar Dr. Mgr Ctl Chennai<br><b>MAS</b></span>
      </div>
    </td>
  </tr>
  <tr class="w3-round train-row" data-train-type="SUF" data-days="DAILY">
    <td colspan="3">
      <span><b>12640</b>&nbsp;&nbsp;BRINDAVAN SF EXP</span><br>
      <span>Daily | Superfast</span>
      <div><img src="images/calendar_black.png"/></div>
      <div style="display:flex;">
        <span><b>17:35</b><br>Jolarpettai Jn<br>JTJ</span>
        <div>--03:40 Hrs.--<br>&nbsp;CC,2S,GEN,PWD&nbsp;</div>
        <span><b>21:15</b><br>Puratchi Thalaivar Dr. Mgr Ctl Chennai<br><b>MAS</b></span>
      </div>
    </td>
  </tr>
</table>
</body></html>
`

func TestParseTrainsBetweenStationsHTML(t *testing.T) {
	trains, err := ParseTrainsBetweenStationsHTML(sampleTBSHTML, "JTJ", "MAS")
	if err != nil {
		t.Fatalf("ParseTrainsBetweenStationsHTML failed: %v", err)
	}
	if len(trains) != 2 {
		t.Fatalf("expected 2 trains, got %d", len(trains))
	}
	if trains[0].TrainNumber != "12608" || trains[0].DepartureTime != "08:40" || trains[0].ArrivalTime != "12:20" {
		t.Fatalf("unexpected train 0: %+v", trains[0])
	}
	if trains[1].TrainNumber != "12640" || trains[1].TrainName != "BRINDAVAN SF EXP" || trains[1].DepartureTime != "17:35" || trains[1].Duration != "03:40 Hrs." || trains[1].Classes != "CC,2S,GEN,PWD" {
		t.Fatalf("unexpected train 1: %+v", trains[1])
	}
}

func TestLiveNTESTrainsBetweenStationsIfEnabled(t *testing.T) {
	if os.Getenv("NTES_LIVE_TEST") != "1" {
		t.Skip("set NTES_LIVE_TEST=1 to run live NTES TBS fetch")
	}
	c := NewClient()
	trains, err := c.FetchTrainsBetweenStations(context.Background(), "JTJ", "MAS")
	if err != nil {
		t.Fatalf("FetchTrainsBetweenStations failed: %v", err)
	}
	if len(trains) == 0 {
		t.Fatalf("expected trains from JTJ to MAS")
	}
	t.Logf("Found %d trains from JTJ to MAS", len(trains))
	for i := 0; i < len(trains) && i < 5; i++ {
		t.Logf("  #%s %s dep=%s arr=%s (%s) [%s]", trains[i].TrainNumber, trains[i].TrainName, trains[i].DepartureTime, trains[i].ArrivalTime, trains[i].Duration, trains[i].DaysOfRun)
	}
}
