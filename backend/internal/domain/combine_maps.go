package domain

import (
	"fmt"
	"math"
	"sort"
	"strings"
)

const (
	// Tolerances on normalized [0..1] canvas coordinates for comparing manual vs crowdsourced blocks.
	platformMaxDXNorm   = 0.30
	platformMaxDYNorm   = 0.22
	crossingMaxDXNorm   = 0.18
	crossingMaxSpanDiff = 0.35
	entranceMaxDistNorm = 0.25
)

// CombineStationMaps merges a user-created `station_map` and a `crowdsourced_map` into one verified layout:
//   - Matched manual + crowdsourced placement -> VerificationStatus="verified", VerificationColor="green"
//   - Mismatched placement or missing crowdsourced data -> VerificationStatus="unverified", VerificationColor="red" (with SuggestedPlacement when available)
func CombineStationMaps(manual *StationLayout, crowdsourced *StationLayout) (StationLayout, bool) {
	hasManual := manual != nil && len(manual.Blocks) > 0
	hasCrowd := crowdsourced != nil && len(crowdsourced.Blocks) > 0
	if !hasManual && !hasCrowd {
		return StationLayout{}, false
	}

	if !hasManual {
		cw := defaultCanvasDim(crowdsourced.CanvasWidth, 720)
		ch := defaultCanvasDim(crowdsourced.CanvasHeight, 380)
		out := *crowdsourced
		out.CanvasWidth = cw
		out.CanvasHeight = ch
		out.Source = "crowdsourced_only"
		out.Blocks = make([]PlatformBlock, 0, len(crowdsourced.Blocks))
		for _, cb := range crowdsourced.Blocks {
			blk := cb
			blk.VerificationStatus = "unverified"
			blk.VerificationColor = "red"
			blk.VerificationNote = "Crowdsourced GPS only — save/verify manual map placement"
			blk.SuggestedPlacement = &BlockPlacement{X: cb.X, Y: cb.Y, Width: cb.Width, Height: cb.Height}
			out.Blocks = append(out.Blocks, blk)
		}
		out.VerifiedCount = 0
		out.UnverifiedCount = len(out.Blocks)
		return out, true
	}

	mw := defaultCanvasDim(manual.CanvasWidth, 720)
	mh := defaultCanvasDim(manual.CanvasHeight, 380)
	cw := mw
	ch := mh
	if hasCrowd {
		cw = defaultCanvasDim(crowdsourced.CanvasWidth, 720)
		ch = defaultCanvasDim(crowdsourced.CanvasHeight, 380)
	}

	out := *manual
	out.CanvasWidth = mw
	out.CanvasHeight = mh
	out.Blocks = make([]PlatformBlock, 0, len(manual.Blocks))

	if !hasCrowd {
		out.Source = "manual_only"
		for _, mb := range manual.Blocks {
			blk := mb
			blk.VerificationStatus = "unverified"
			blk.VerificationColor = "red"
			blk.VerificationNote = "No crowdsourced GPS/barometer data yet"
			out.Blocks = append(out.Blocks, blk)
		}
		out.VerifiedCount = 0
		out.UnverifiedCount = len(out.Blocks)
		return out, true
	}

	out.Source = "combined"
	out.SourceVersion = crowdsourced.SourceVersion
	out.UserCount = crowdsourced.UserCount

	// Index crowdsourced blocks
	csPlatforms := make(map[string]PlatformBlock)
	csCrossingsByKind := make(map[string][]PlatformBlock)
	csEntrances := make([]PlatformBlock, 0)
	matchedCS := make(map[string]bool)

	for _, cb := range crowdsourced.Blocks {
		switch cb.Kind {
		case "platform":
			key := normPlatformKey(cb.PlatformNumber)
			if key != "" {
				csPlatforms[key] = cb
			}
		case "footbridge", "underpass":
			csCrossingsByKind[cb.Kind] = append(csCrossingsByKind[cb.Kind], cb)
		case "entrance":
			csEntrances = append(csEntrances, cb)
		}
	}

	// Precompute relative vertical order rank for platforms shared by manual and crowdsourced maps.
	manualRanks, crowdRanks := sharedPlatformVerticalRanks(manual.Blocks, csPlatforms, mh, ch)

	verifiedCount := 0
	unverifiedCount := 0

	for _, mb := range manual.Blocks {
		blk := mb
		switch mb.Kind {
		case "platform":
			key := normPlatformKey(mb.PlatformNumber)
			cb, exists := csPlatforms[key]
			if !exists {
				blk.VerificationStatus = "unverified"
				blk.VerificationColor = "red"
				blk.VerificationNote = fmt.Sprintf("No crowdsourced data for Platform %s yet", mb.PlatformNumber)
				unverifiedCount++
			} else {
				matchedCS[cb.ID] = true
				blk.Lat = cb.Lat
				blk.Lon = cb.Lon
				blk.UserCount = cb.UserCount
				blk.Confidence = cb.Confidence

				mCx, mCy := blockCenterNorm(mb, mw, mh)
				cCx, cCy := blockCenterNorm(cb, cw, ch)
				dx := math.Abs(mCx - cCx)
				dy := math.Abs(mCy - cCy)
				rankMatches := true
				if len(manualRanks) >= 2 {
					rankMatches = manualRanks[key] == crowdRanks[key]
				}

				if rankMatches && dy <= platformMaxDYNorm && dx <= platformMaxDXNorm {
					blk.VerificationStatus = "verified"
					blk.VerificationColor = "green"
					blk.VerificationNote = fmt.Sprintf("Matches crowdsourced GPS (%d users)", maxInt(cb.UserCount, 1))
					verifiedCount++
				} else {
					blk.VerificationStatus = "unverified"
					blk.VerificationColor = "red"
					if !rankMatches {
						blk.VerificationNote = fmt.Sprintf("Platform %s vertical order differs from crowdsourced GPS traces", mb.PlatformNumber)
					} else {
						blk.VerificationNote = fmt.Sprintf("Platform %s placement differs from crowdsourced GPS traces", mb.PlatformNumber)
					}
					blk.SuggestedPlacement = scalePlacement(cb, cw, ch, mw, mh)
					unverifiedCount++
				}
			}

		case "footbridge", "underpass":
			candidates := csCrossingsByKind[mb.Kind]
			if len(candidates) == 0 {
				blk.VerificationStatus = "unverified"
				blk.VerificationColor = "red"
				blk.VerificationNote = fmt.Sprintf("No crowdsourced %s data yet", mb.Kind)
				unverifiedCount++
			} else {
				mCx, mCy := blockCenterNorm(mb, mw, mh)
				best := candidates[0]
				bestDX := math.Abs(mCx - centerXNorm(best, cw))
				for _, c := range candidates[1:] {
					dx := math.Abs(mCx - centerXNorm(c, cw))
					if dx < bestDX {
						best = c
						bestDX = dx
					}
				}
				matchedCS[best.ID] = true
				blk.Lat = best.Lat
				blk.Lon = best.Lon
				blk.UserCount = best.UserCount
				blk.Confidence = best.Confidence
				blk.Coordinates = scaleWaypoints(best.Coordinates, cw, ch, mw, mh)

				_, cCy := blockCenterNorm(best, cw, ch)
				mHSpan := float64(mb.Height) / float64(mh)
				cHSpan := float64(best.Height) / float64(ch)
				spanMatches := math.Abs(mHSpan-cHSpan) <= crossingMaxSpanDiff && math.Abs(mCy-cCy) <= 0.25

				if bestDX <= crossingMaxDXNorm && spanMatches {
					blk.VerificationStatus = "verified"
					blk.VerificationColor = "green"
					blk.VerificationNote = fmt.Sprintf("Matches crowdsourced %s (%d users)", mb.Kind, maxInt(best.UserCount, 1))
					verifiedCount++
				} else {
					blk.VerificationStatus = "unverified"
					blk.VerificationColor = "red"
					blk.VerificationNote = "Footover bridge placement differs from crowdsourced GPS traces"
					blk.SuggestedPlacement = scalePlacement(best, cw, ch, mw, mh)
					unverifiedCount++
				}
			}

		case "entrance":
			if len(csEntrances) == 0 {
				blk.VerificationStatus = "unverified"
				blk.VerificationColor = "red"
				blk.VerificationNote = "No crowdsourced entrance data yet"
				unverifiedCount++
			} else {
				mCx, mCy := blockCenterNorm(mb, mw, mh)
				best := csEntrances[0]
				bestDist := math.Hypot(mCx-centerXNorm(best, cw), mCy-centerYNorm(best, ch))
				for _, c := range csEntrances[1:] {
					d := math.Hypot(mCx-centerXNorm(c, cw), mCy-centerYNorm(c, ch))
					if d < bestDist {
						best = c
						bestDist = d
					}
				}
				matchedCS[best.ID] = true
				blk.Lat = best.Lat
				blk.Lon = best.Lon
				blk.UserCount = best.UserCount
				blk.Confidence = best.Confidence
				if bestDist <= entranceMaxDistNorm {
					blk.VerificationStatus = "verified"
					blk.VerificationColor = "green"
					blk.VerificationNote = fmt.Sprintf("Matches crowdsourced entrance (%d users)", maxInt(best.UserCount, 1))
					verifiedCount++
				} else {
					blk.VerificationStatus = "unverified"
					blk.VerificationColor = "red"
					blk.VerificationNote = "Entrance placement differs from crowdsourced GPS traces"
					blk.SuggestedPlacement = scalePlacement(best, cw, ch, mw, mh)
					unverifiedCount++
				}
			}

		default:
			blk.VerificationStatus = "unverified"
			blk.VerificationColor = "red"
			blk.VerificationNote = "Unverified element"
			unverifiedCount++
		}

		out.Blocks = append(out.Blocks, blk)
	}

	// Include any crowdsourced platforms/bridges not yet present in the manual map as Red (unverified).
	for _, cb := range crowdsourced.Blocks {
		if matchedCS[cb.ID] {
			continue
		}
		scaled := scalePlacement(cb, cw, ch, mw, mh)
		blk := cb
		blk.X = scaled.X
		blk.Y = scaled.Y
		blk.Width = scaled.Width
		blk.Height = scaled.Height
		blk.Coordinates = scaleWaypoints(cb.Coordinates, cw, ch, mw, mh)
		blk.VerificationStatus = "unverified"
		blk.VerificationColor = "red"
		blk.VerificationNote = "Found in crowdsourced GPS only — missing from manual map"
		blk.SuggestedPlacement = scaled
		out.Blocks = append(out.Blocks, blk)
		unverifiedCount++
	}

	out.VerifiedCount = verifiedCount
	out.UnverifiedCount = unverifiedCount
	return out, true
}

func sharedPlatformVerticalRanks(
	manualBlocks []PlatformBlock,
	csPlatforms map[string]PlatformBlock,
	mh, ch int,
) (map[string]int, map[string]int) {
	type ranked struct {
		key string
		cy  float64
	}
	var mList, cList []ranked
	for _, mb := range manualBlocks {
		if mb.Kind != "platform" {
			continue
		}
		key := normPlatformKey(mb.PlatformNumber)
		if cb, ok := csPlatforms[key]; ok {
			mList = append(mList, ranked{key: key, cy: centerYNorm(mb, mh)})
			cList = append(cList, ranked{key: key, cy: centerYNorm(cb, ch)})
		}
	}
	sort.Slice(mList, func(i, j int) bool {
		if mList[i].cy == mList[j].cy {
			return mList[i].key < mList[j].key
		}
		return mList[i].cy < mList[j].cy
	})
	sort.Slice(cList, func(i, j int) bool {
		if cList[i].cy == cList[j].cy {
			return cList[i].key < cList[j].key
		}
		return cList[i].cy < cList[j].cy
	})
	mRank := make(map[string]int, len(mList))
	for i, it := range mList {
		mRank[it.key] = i
	}
	cRank := make(map[string]int, len(cList))
	for i, it := range cList {
		cRank[it.key] = i
	}
	return mRank, cRank
}

func normPlatformKey(raw string) string {
	return strings.ToLower(strings.TrimSpace(raw))
}

func defaultCanvasDim(v, fallback int) int {
	if v <= 0 {
		return fallback
	}
	return v
}

func blockCenterNorm(b PlatformBlock, cw, ch int) (float64, float64) {
	return centerXNorm(b, cw), centerYNorm(b, ch)
}

func centerXNorm(b PlatformBlock, cw int) float64 {
	return (float64(b.X) + float64(b.Width)/2.0) / float64(cw)
}

func centerYNorm(b PlatformBlock, ch int) float64 {
	return (float64(b.Y) + float64(b.Height)/2.0) / float64(ch)
}

func scalePlacement(b PlatformBlock, srcW, srcH, dstW, dstH int) *BlockPlacement {
	sx := float64(dstW) / float64(srcW)
	sy := float64(dstH) / float64(srcH)
	return &BlockPlacement{
		X:      int(math.Round(float64(b.X) * sx)),
		Y:      int(math.Round(float64(b.Y) * sy)),
		Width:  maxInt(int(math.Round(float64(b.Width)*sx)), 12),
		Height: maxInt(int(math.Round(float64(b.Height)*sy)), 16),
	}
}

func scaleWaypoints(wps []BridgeWaypoint, srcW, srcH, dstW, dstH int) []BridgeWaypoint {
	if len(wps) == 0 {
		return nil
	}
	sx := float64(dstW) / float64(srcW)
	sy := float64(dstH) / float64(srcH)
	out := make([]BridgeWaypoint, len(wps))
	for i, wp := range wps {
		wp.X = int(math.Round(float64(wp.X) * sx))
		wp.Y = int(math.Round(float64(wp.Y) * sy))
		out[i] = wp
	}
	return out
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}
