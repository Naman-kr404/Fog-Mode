package dynamodb

import (
	"context"
	"errors"
	"fmt"
	"strings"

	"fogmode/internal/config"
	"fogmode/internal/domain"
	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/feature/dynamodb/attributevalue"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb/types"
)

// NavigationAPI defines the DynamoDB client operations used by NavigationStore.
type NavigationAPI interface {
	GetItem(ctx context.Context, params *dynamodb.GetItemInput, optFns ...func(*dynamodb.Options)) (*dynamodb.GetItemOutput, error)
	DescribeTable(ctx context.Context, params *dynamodb.DescribeTableInput, optFns ...func(*dynamodb.Options)) (*dynamodb.DescribeTableOutput, error)
	CreateTable(ctx context.Context, params *dynamodb.CreateTableInput, optFns ...func(*dynamodb.Options)) (*dynamodb.CreateTableOutput, error)
}

// NavigationStore reads ML-generated station navigation graphs from DynamoDB (`station_layouts`).
type NavigationStore struct {
	client    NavigationAPI
	tableName string
}

// NewNavigationStore creates a NavigationStore and ensures `station_layouts` exists if configured.
func NewNavigationStore(ctx context.Context, cfg config.Config) (*NavigationStore, error) {
	ddbClient, err := newDynamoDBClient(ctx, cfg)
	if err != nil {
		return nil, err
	}
	store := NewNavigationStoreWithClient(ddbClient, cfg.DynamoDBNavLayoutsTable)
	if cfg.DynamoDBAutoCreate {
		if err := store.EnsureTable(ctx); err != nil {
			return nil, err
		}
	}
	return store, nil
}

// NewNavigationStoreWithClient wraps an existing DynamoDB client.
func NewNavigationStoreWithClient(client NavigationAPI, tableName string) *NavigationStore {
	if strings.TrimSpace(tableName) == "" {
		tableName = "station_layouts"
	}
	return &NavigationStore{client: client, tableName: tableName}
}

func (s *NavigationStore) EnsureTable(ctx context.Context) error {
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
				AttributeName: aws.String("station_id"),
				AttributeType: types.ScalarAttributeTypeS,
			},
		},
		KeySchema: []types.KeySchemaElement{
			{
				AttributeName: aws.String("station_id"),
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

func (s *NavigationStore) GetNavigationLayout(ctx context.Context, stationID string) (domain.StationNavigationLayout, bool, error) {
	code := strings.ToUpper(strings.TrimSpace(stationID))
	if code == "" {
		return domain.StationNavigationLayout{}, false, nil
	}

	out, err := s.client.GetItem(ctx, &dynamodb.GetItemInput{
		TableName: aws.String(s.tableName),
		Key: map[string]types.AttributeValue{
			"station_id": &types.AttributeValueMemberS{Value: code},
		},
	})
	if err != nil {
		return domain.StationNavigationLayout{}, false, fmt.Errorf("dynamodb GetItem(%s): %w", code, err)
	}
	if len(out.Item) == 0 {
		return domain.StationNavigationLayout{}, false, nil
	}

	var layout domain.StationNavigationLayout
	if err := attributevalue.UnmarshalMap(out.Item, &layout); err != nil {
		return domain.StationNavigationLayout{}, false, fmt.Errorf("dynamodb unmarshal navigation layout: %w", err)
	}
	if layout.Nodes == nil {
		layout.Nodes = make([]domain.NavigationNode, 0)
	}
	if layout.Edges == nil {
		layout.Edges = make([]domain.NavigationEdge, 0)
	}
	if layout.Platforms == nil {
		layout.Platforms = make(map[string]domain.PlatformAnchorIndex)
	}
	return layout, true, nil
}
