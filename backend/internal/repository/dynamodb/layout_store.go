package dynamodb

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"

	"fogmode/internal/config"
	"fogmode/internal/domain"
	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/feature/dynamodb/attributevalue"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb/types"
	"github.com/google/uuid"
)

// API defines the subset of AWS DynamoDB client operations used by LayoutStore.
type API interface {
	GetItem(ctx context.Context, params *dynamodb.GetItemInput, optFns ...func(*dynamodb.Options)) (*dynamodb.GetItemOutput, error)
	PutItem(ctx context.Context, params *dynamodb.PutItemInput, optFns ...func(*dynamodb.Options)) (*dynamodb.PutItemOutput, error)
	Scan(ctx context.Context, params *dynamodb.ScanInput, optFns ...func(*dynamodb.Options)) (*dynamodb.ScanOutput, error)
	DescribeTable(ctx context.Context, params *dynamodb.DescribeTableInput, optFns ...func(*dynamodb.Options)) (*dynamodb.DescribeTableOutput, error)
	CreateTable(ctx context.Context, params *dynamodb.CreateTableInput, optFns ...func(*dynamodb.Options)) (*dynamodb.CreateTableOutput, error)
}

// LayoutStore persists StationLayout documents in AWS DynamoDB keyed by station_code.
type LayoutStore struct {
	client    API
	tableName string
}

// NewLayoutStore creates a LayoutStore using explicit credentials (if provided) or the default AWS credential chain.
func NewLayoutStore(ctx context.Context, cfg config.Config) (*LayoutStore, error) {
	return newLayoutStoreForTable(ctx, cfg, cfg.DynamoDBLayoutsTable)
}

// NewCrowdsourcedMapStore creates a DynamoDB store backed by the dedicated `crowdsourced_map` table.
func NewCrowdsourcedMapStore(ctx context.Context, cfg config.Config) (*LayoutStore, error) {
	return newLayoutStoreForTable(ctx, cfg, cfg.DynamoDBCrowdsourcedMapTable)
}

func newLayoutStoreForTable(ctx context.Context, cfg config.Config, tableName string) (*LayoutStore, error) {
	ddbClient, err := newDynamoDBClient(ctx, cfg)
	if err != nil {
		return nil, err
	}

	store := NewLayoutStoreWithClient(ddbClient, tableName)
	if cfg.DynamoDBAutoCreate {
		if err := store.EnsureTable(ctx); err != nil {
			return nil, err
		}
	}
	return store, nil
}

// NewLayoutStoreWithClient wraps an existing DynamoDB API client (useful for tests).
func NewLayoutStoreWithClient(client API, tableName string) *LayoutStore {
	if strings.TrimSpace(tableName) == "" {
		tableName = "fogmode_station_layouts"
	}
	return &LayoutStore{
		client:    client,
		tableName: tableName,
	}
}

// EnsureTable verifies the DynamoDB table exists and creates it on-demand if missing.
func (s *LayoutStore) EnsureTable(ctx context.Context) error {
	_, err := s.client.DescribeTable(ctx, &dynamodb.DescribeTableInput{
		TableName: aws.String(s.tableName),
	})
	if err == nil {
		return nil
	}

	var notFound *types.ResourceNotFoundException
	if !errors.As(err, &notFound) {
		return fmt.Errorf("dynamodb DescribeTable(%s) failed: %w", s.tableName, err)
	}

	_, err = s.client.CreateTable(ctx, &dynamodb.CreateTableInput{
		TableName: aws.String(s.tableName),
		AttributeDefinitions: []types.AttributeDefinition{
			{
				AttributeName: aws.String("station_code"),
				AttributeType: types.ScalarAttributeTypeS,
			},
		},
		KeySchema: []types.KeySchemaElement{
			{
				AttributeName: aws.String("station_code"),
				KeyType:       types.KeyTypeHash,
			},
		},
		BillingMode: types.BillingModePayPerRequest,
	})
	if err != nil {
		var inUse *types.ResourceInUseException
		if !errors.As(err, &inUse) {
			return fmt.Errorf("dynamodb CreateTable(%s) failed: %w", s.tableName, err)
		}
	}

	return waitForTableActive(ctx, s.client, s.tableName)
}

func (s *LayoutStore) GetStationLayout(ctx context.Context, stationCode string) (domain.StationLayout, bool, error) {
	code := strings.ToUpper(strings.TrimSpace(stationCode))
	if code == "" {
		return domain.StationLayout{}, false, nil
	}

	out, err := s.client.GetItem(ctx, &dynamodb.GetItemInput{
		TableName: aws.String(s.tableName),
		Key: map[string]types.AttributeValue{
			"station_code": &types.AttributeValueMemberS{Value: code},
		},
	})
	if err != nil {
		return domain.StationLayout{}, false, fmt.Errorf("dynamodb GetItem(%s): %w", code, err)
	}
	if len(out.Item) == 0 {
		return domain.StationLayout{}, false, nil
	}

	var layout domain.StationLayout
	if err := attributevalue.UnmarshalMap(out.Item, &layout); err != nil {
		return domain.StationLayout{}, false, fmt.Errorf("dynamodb unmarshal layout: %w", err)
	}
	if layout.Blocks == nil {
		layout.Blocks = make([]domain.PlatformBlock, 0)
	}
	return layout, true, nil
}

func (s *LayoutStore) SaveStationLayout(ctx context.Context, layout domain.StationLayout) (domain.StationLayout, error) {
	code := strings.ToUpper(strings.TrimSpace(layout.StationCode))
	if code == "" {
		return domain.StationLayout{}, errors.New("station_code is required")
	}
	layout.StationCode = code
	if strings.TrimSpace(layout.StationName) == "" {
		layout.StationName = code
	}
	if layout.CanvasWidth <= 0 {
		layout.CanvasWidth = 720
	}
	if layout.CanvasHeight <= 0 {
		layout.CanvasHeight = 380
	}
	layout.UpdatedAt = time.Now().UTC()
	if len(layout.Blocks) == 0 {
		layout.Blocks = make([]domain.PlatformBlock, 0)
	}
	for i := range layout.Blocks {
		if layout.Blocks[i].ID == "" {
			layout.Blocks[i].ID = uuid.NewString()
		}
		if layout.Blocks[i].Kind == "" {
			layout.Blocks[i].Kind = "platform"
		}
	}

	item, err := attributevalue.MarshalMap(layout)
	if err != nil {
		return domain.StationLayout{}, fmt.Errorf("dynamodb marshal layout: %w", err)
	}

	if _, err := s.client.PutItem(ctx, &dynamodb.PutItemInput{
		TableName: aws.String(s.tableName),
		Item:      item,
	}); err != nil {
		return domain.StationLayout{}, fmt.Errorf("dynamodb PutItem(%s): %w", code, err)
	}

	return layout, nil
}

func (s *LayoutStore) ListStationLayouts(ctx context.Context) ([]domain.StationLayout, error) {
	layouts := make([]domain.StationLayout, 0)
	var startKey map[string]types.AttributeValue

	for {
		out, err := s.client.Scan(ctx, &dynamodb.ScanInput{
			TableName:         aws.String(s.tableName),
			ExclusiveStartKey: startKey,
		})
		if err != nil {
			return nil, fmt.Errorf("dynamodb Scan(%s): %w", s.tableName, err)
		}

		var page []domain.StationLayout
		if err := attributevalue.UnmarshalListOfMaps(out.Items, &page); err != nil {
			return nil, fmt.Errorf("dynamodb unmarshal layouts: %w", err)
		}
		layouts = append(layouts, page...)

		if len(out.LastEvaluatedKey) == 0 {
			break
		}
		startKey = out.LastEvaluatedKey
	}

	sort.Slice(layouts, func(i, j int) bool {
		return layouts[i].StationCode < layouts[j].StationCode
	})
	return layouts, nil
}
