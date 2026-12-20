package dynamodb

import (
	"context"
	"testing"
	"time"

	"fogmode/internal/domain"
	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb/types"
)

type fakeTelemetryDDB struct {
	items       []map[string]types.AttributeValue
	tableExists bool
	created     bool
	ttlEnabled  bool
	ttlAttr     string
}

func (f *fakeTelemetryDDB) PutItem(_ context.Context, params *dynamodb.PutItemInput, _ ...func(*dynamodb.Options)) (*dynamodb.PutItemOutput, error) {
	f.items = append(f.items, params.Item)
	return &dynamodb.PutItemOutput{}, nil
}

func (f *fakeTelemetryDDB) Query(_ context.Context, params *dynamodb.QueryInput, _ ...func(*dynamodb.Options)) (*dynamodb.QueryOutput, error) {
	pk := params.ExpressionAttributeValues[":pk"].(*types.AttributeValueMemberS).Value
	out := make([]map[string]types.AttributeValue, 0)
	for _, it := range f.items {
		if v, ok := it["station_date_key"].(*types.AttributeValueMemberS); ok && v.Value == pk {
			out = append(out, it)
		}
	}
	return &dynamodb.QueryOutput{Items: out}, nil
}

func (f *fakeTelemetryDDB) DescribeTable(_ context.Context, _ *dynamodb.DescribeTableInput, _ ...func(*dynamodb.Options)) (*dynamodb.DescribeTableOutput, error) {
	if !f.tableExists {
		return nil, &types.ResourceNotFoundException{}
	}
	return &dynamodb.DescribeTableOutput{
		Table: &types.TableDescription{TableStatus: types.TableStatusActive},
	}, nil
}

func (f *fakeTelemetryDDB) CreateTable(_ context.Context, _ *dynamodb.CreateTableInput, _ ...func(*dynamodb.Options)) (*dynamodb.CreateTableOutput, error) {
	f.tableExists = true
	f.created = true
	return &dynamodb.CreateTableOutput{}, nil
}

func (f *fakeTelemetryDDB) DescribeTimeToLive(_ context.Context, _ *dynamodb.DescribeTimeToLiveInput, _ ...func(*dynamodb.Options)) (*dynamodb.DescribeTimeToLiveOutput, error) {
	status := types.TimeToLiveStatusDisabled
	if f.ttlEnabled {
		status = types.TimeToLiveStatusEnabled
	}
	return &dynamodb.DescribeTimeToLiveOutput{
		TimeToLiveDescription: &types.TimeToLiveDescription{
			TimeToLiveStatus: status,
			AttributeName:    aws.String(f.ttlAttr),
		},
	}, nil
}

func (f *fakeTelemetryDDB) UpdateTimeToLive(_ context.Context, params *dynamodb.UpdateTimeToLiveInput, _ ...func(*dynamodb.Options)) (*dynamodb.UpdateTimeToLiveOutput, error) {
	f.ttlEnabled = aws.ToBool(params.TimeToLiveSpecification.Enabled)
	f.ttlAttr = aws.ToString(params.TimeToLiveSpecification.AttributeName)
	return &dynamodb.UpdateTimeToLiveOutput{}, nil
}

func TestTelemetryStoreCreateTableTTLAndRoundTrip(t *testing.T) {
	fake := &fakeTelemetryDDB{}
	store := NewTelemetryStoreWithClient(fake, "station_telemetry")

	if err := store.EnsureTable(context.Background()); err != nil {
		t.Fatalf("EnsureTable failed: %v", err)
	}
	if !fake.created {
		t.Fatalf("expected dedicated telemetry table to be created")
	}
	if !fake.ttlEnabled || fake.ttlAttr != "expires_at" {
		t.Fatalf("expected 7-day TTL enabled on expires_at, got enabled=%v attr=%q", fake.ttlEnabled, fake.ttlAttr)
	}

	now := time.Now().UTC().Truncate(time.Second)
	samples := make([]domain.TelemetrySample, 60)
	alt := 412.5
	press := 968.2
	for i := range samples {
		samples[i] = domain.TelemetrySample{
			RecordedAt:       now.Add(time.Duration(i) * time.Second),
			Latitude:         12.5698,
			Longitude:        78.5736,
			GpsAltitudeM:     &alt,
			BarometerPresent: true,
			PressureHpa:      &press,
			BaroAltitudeM:    &alt,
		}
	}

	saved, err := store.SaveTelemetryChunk(context.Background(), domain.StationTelemetryChunk{
		StationCode: "jtj",
		SessionID:   "sess-1",
		Samples:     samples,
	})
	if err != nil {
		t.Fatalf("SaveTelemetryChunk failed: %v", err)
	}

	if saved.StationCode != "JTJ" || saved.SampleCount != 60 {
		t.Fatalf("unexpected saved metadata: %+v", saved)
	}
	minExpectedTTL := time.Now().UTC().Add(6*24*time.Hour + 23*time.Hour).Unix()
	if saved.ExpiresAt < minExpectedTTL {
		t.Fatalf("expected 7-day TTL expiry, got %d", saved.ExpiresAt)
	}

	list, err := store.ListStationTelemetry(context.Background(), "JTJ", now.Format("2006-01-02"), 10)
	if err != nil {
		t.Fatalf("ListStationTelemetry failed: %v", err)
	}
	if len(list) != 1 || len(list[0].Samples) != 60 {
		t.Fatalf("expected 1 chunk with 60 samples, got %d chunks", len(list))
	}
}
