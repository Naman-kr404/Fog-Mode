package ntes

import "testing"

const sampleNTESHTML = `
<!DOCTYPE HTML>
<html>
<head><title>12608 - LALBAGH SF EXP</title></head>
<body>
<header class="w3-top w3-bar w3-theme w3-dark-gray">
  <div style="width: 100%;text-align: center;">
    <b>12608 - LALBAGH SF EXP</b><br>
  </div>
  <div class="panel w3-green"><b>Running late by 18 Min near BWT</b></div>
</header>
<div class="w3-card-2 w3-light-grey stopRow">
  <div class="w3-container" style="float:left;width:120px;text-align:right;">
    <span><b>&nbsp;SRC&nbsp;</b></span><br>
    <span><b>&nbsp;SRC&nbsp;</b></span>
  </div>
  <div class="w3-bar-block w3-border"></div>
  <div class="w3-container" style="float:right;flex:1;display:flex;">
    <div class="w3-container" style="float:left;flex:1;">
      <span><b>KSR BENGALURU</b><br>
        <div class="w3-container"><div><b>SBC <span class="w3-round w3-orange">PF 1*</span></b></div></div>
      </span>
    </div>
    <div class="w3-container" style="float:right;text-align:right;">
      <span><b>06:25 15-Dec</b></span><br>
      <span><b>06:25 15-Dec</b><br><span class="w3-round w3-green">On Time</span></span>
    </div>
  </div>
</div>
<div class="w3-card-2 w3-light-grey stopRow currentStation">
  <div class="w3-container" style="float:left;width:120px;text-align:right;">
    <span><b>08:30 15-Dec</b></span><br>
    <span><b>08:48 15-Dec*</b><br><span class="w3-round w3-red">18 Min</span></span>
  </div>
  <div class="w3-bar-block w3-border"></div>
  <div class="w3-container" style="float:right;flex:1;display:flex;">
    <div class="w3-container" style="float:left;flex:1;">
      <span><b>JOLARPETTAI JN</b><br>
        <div class="w3-container"><div><b>JTJ <span class="w3-round w3-orange">PF 2*</span></b></div></div>
        <br><b>148</b> KMs
      </span>
    </div>
    <div class="w3-container" style="float:right;text-align:right;">
      <span><b>08:32 15-Dec</b></span><br>
      <span><b>08:50 15-Dec*</b><br><span class="w3-round w3-red">18 Min</span></span>
    </div>
  </div>
</div>
</body>
</html>
`

func TestParseFullRunningHTML(t *testing.T) {
	details, err := ParseFullRunningHTML(sampleNTESHTML, "12608", "2026-12-15")
	if err != nil {
		t.Fatalf("ParseFullRunningHTML failed: %v", err)
	}
	if details.TrainName != "LALBAGH SF EXP" {
		t.Fatalf("expected LALBAGH SF EXP, got %q", details.TrainName)
	}
	if details.LiveStatusBanner != "Running late by 18 Min near BWT" {
		t.Fatalf("unexpected banner: %q", details.LiveStatusBanner)
	}
	if len(details.Stops) != 2 {
		t.Fatalf("expected 2 stops, got %d", len(details.Stops))
	}

	jtj := details.Stops[1]
	if jtj.StationCode != "JTJ" || jtj.StationName != "JOLARPETTAI JN" {
		t.Fatalf("unexpected JTJ stop: %+v", jtj)
	}
	if jtj.Platform != "2" || !jtj.PlatformTentative {
		t.Fatalf("expected tentative PF 2, got %q tentative=%v", jtj.Platform, jtj.PlatformTentative)
	}
	if jtj.ArrivalDelayMin != 18 {
		t.Fatalf("expected 18m arrival delay, got %d", jtj.ArrivalDelayMin)
	}
	if jtj.DistanceKM != 148 {
		t.Fatalf("expected 148km, got %d", jtj.DistanceKM)
	}
	if details.CurrentStation != "JOLARPETTAI JN (JTJ)" {
		t.Fatalf("unexpected current station: %q", details.CurrentStation)
	}
}

func TestParseDelayBadgeMinutes(t *testing.T) {
	if got := parseDelayBadgeMinutes("On Time"); got != 0 {
		t.Fatalf("expected 0, got %d", got)
	}
	if got := parseDelayBadgeMinutes("18 Min"); got != 18 {
		t.Fatalf("expected 18, got %d", got)
	}
	if got := parseDelayBadgeMinutes("1 Hr 15 Min"); got != 75 {
		t.Fatalf("expected 75, got %d", got)
	}
}
