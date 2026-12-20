package dynamodb

import (
	"context"
	"os"
	"testing"

	"fogmode/internal/config"
	"fogmode/internal/domain"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb/types"
)

type fakeDDBClient struct {
	items       map[string]map[string]types.AttributeValue
	tableExists bool
	created     bool
}

func newFakeDDBClient() *fakeDDBClient {
	return &fakeDDBClient{
		items:       make(map[string]map[string]types.AttributeValue),
		tableExists: false,
	}
}

func (f *fakeDDBClient) GetItem(_ context.Context, params *dynamodb.GetItemInput, _ ...func(*dynamodb.Options)) (*dynamodb.GetItemOutput, error) {
	k := params.Key["station_code"].(*types.AttributeValueMemberS).Value
	item := f.items[k]
	return &dynamodb.GetItemOutput{Item: item}, nil
}

func (f *fakeDDBClient) PutItem(_ context.Context, params *dynamodb.PutItemInput, _ ...func(*dynamodb.Options)) (*dynamodb.PutItemOutput, error) {
	k := params.Item["station_code"].(*types.AttributeValueMemberS).Value
	f.items[k] = params.Item
	return &dynamodb.PutItemOutput{}, nil
}

func (f *fakeDDBClient) Scan(_ context.Context, _ *dynamodb.ScanInput, _ ...func(*dynamodb.Options)) (*dynamodb.ScanOutput, error) {
	out := make([]map[string]types.AttributeValue, 0, len(f.items))
	for _, item := range f.items {
		out = append(out, item)
	}
	return &dynamodb.ScanOutput{Items: out}, nil
}

func (f *fakeDDBClient) DescribeTable(_ context.Context, _ *dynamodb.DescribeTableInput, _ ...func(*dynamodb.Options)) (*dynamodb.DescribeTableOutput, error) {
	if !f.tableExists {
		return nil, &types.ResourceNotFoundException{}
	}
	return &dynamodb.DescribeTableOutput{
		Table: &types.TableDescription{
			TableStatus: types.TableStatusActive,
		},
	}, nil
}

func (f *fakeDDBClient) CreateTable(_ context.Context, _ *dynamodb.CreateTableInput, _ ...func(*dynamodb.Options)) (*dynamodb.CreateTableOutput, error) {
	f.tableExists = true
	f.created = true
	return &dynamodb.CreateTableOutput{}, nil
}

func TestLayoutStoreCRUDAndEnsureTable(t *testing.T) {
	ctx := context.Background()
	fake := newFakeDDBClient()
	store := NewLayoutStoreWithClient(fake, "fogmode_station_layouts")

	if err := store.EnsureTable(ctx); err != nil {
		t.Fatalf("EnsureTable failed: %v", err)
	}
	if !fake.created {
		t.Fatalf("expected CreateTable to be called when missing")
	}

	// Empty lookup returns found=false
	_, found, err := store.GetStationLayout(ctx, "JTJ")
	if err != nil || found {
		t.Fatalf("expected not found initially, got found=%v err=%v", found, err)
	}

	// Save layout (lowercase code normalized to uppercase)
	saved, err := store.SaveStationLayout(ctx, domain.StationLayout{
		StationCode: "jtj",
		StationName: "Jolarpettai Junction",
		Notes:       "Central footbridge",
		Blocks: []domain.PlatformBlock{
			{Kind: "platform", PlatformNumber: "2", X: 60, Y: 100, Width: 340, Height: 42},
			{Kind: "platform", PlatformNumber: "5", X: 60, Y: 250, Width: 340, Height: 42},
		},
	})
	if err != nil {
		t.Fatalf("SaveStationLayout failed: %v", err)
	}
	if saved.StationCode != "JTJ" || saved.CanvasWidth != 720 || len(saved.Blocks) != 2 || saved.Blocks[0].ID == "" {
		t.Fatalf("unexpected saved layout: %+v", saved)
	}

	// Retrieve saved layout
	got, found, err := store.GetStationLayout(ctx, "JTJ")
	if err != nil || !found {
		t.Fatalf("expected JTJ layout to be found, got found=%v err=%v", found, err)
	}
	if got.StationName != "Jolarpettai Junction" || len(got.Blocks) != 2 || got.Blocks[1].PlatformNumber != "5" {
		t.Fatalf("unexpected retrieved layout: %+v", got)
	}

	// Save second layout and verify sorted ListStationLayouts
	_, err = store.SaveStationLayout(ctx, domain.StationLayout{
		StationCode: "CNB",
		Blocks: []domain.PlatformBlock{
			{PlatformNumber: "1", X: 40, Y: 40, Width: 300, Height: 40},
		},
	})
	if err != nil {
		t.Fatalf("SaveStationLayout CNB failed: %v", err)
	}

	all, err := store.ListStationLayouts(ctx)
	if err != nil {
		t.Fatalf("ListStationLayouts failed: %v", err)
	}
	if len(all) != 2 || all[0].StationCode != "CNB" || all[1].StationCode != "JTJ" {
		t.Fatalf("expected sorted [CNB, JTJ], got %+v", all)
	}
}

func TestLiveDynamoDBTableSchemaIfEnabled(t *testing.T) {
	if os.Getenv("DDB_LIVE_TEST") != "1" {
		t.Skip("set DDB_LIVE_TEST=1 to check live DynamoDB table")
	}
	cfg := config.Load()
	ctx := context.Background()
	store, err := NewLayoutStore(ctx, cfg)
	if err != nil {
		t.Fatalf("NewLayoutStore failed: %v", err)
	}
	layouts, err := store.ListStationLayouts(ctx)
	if err != nil {
		t.Fatalf("ListStationLayouts(%s) failed: %v", cfg.DynamoDBLayoutsTable, err)
	}
	t.Logf("Table=%s Region=%s ExistingLayouts=%d", cfg.DynamoDBLayoutsTable, cfg.AWSRegion, len(layouts))
}
