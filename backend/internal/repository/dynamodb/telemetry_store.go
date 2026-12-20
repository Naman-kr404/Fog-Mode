package dynamodb

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"

	"fogmode/internal/config"
	"fogmode/internal/domain"
	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/feature/dynamodb/attributevalue"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb/types"
)

// TelemetryAPI defines the DynamoDB client operations used by TelemetryStore.
type TelemetryAPI interface {
	PutItem(ctx context.Context, params *dynamodb.PutItemInput, optFns ...func(*dynamodb.Options)) (*dynamodb.PutItemOutput, error)
	Query(ctx context.Context, params *dynamodb.QueryInput, optFns ...func(*dynamodb.Options)) (*dynamodb.QueryOutput, error)
	DescribeTable(ctx context.Context, params *dynamodb.DescribeTableInput, optFns ...func(*dynamodb.Options)) (*dynamodb.DescribeTableOutput, error)
	CreateTable(ctx context.Context, params *dynamodb.CreateTableInput, optFns ...func(*dynamodb.Options)) (*dynamodb.CreateTableOutput, error)
	DescribeTimeToLive(ctx context.Context, params *dynamodb.DescribeTimeToLiveInput, optFns ...func(*dynamodb.Options)) (*dynamodb.DescribeTimeToLiveOutput, error)
	UpdateTimeToLive(ctx context.Context, params *dynamodb.UpdateTimeToLiveInput, optFns ...func(*dynamodb.Options)) (*dynamodb.UpdateTimeToLiveOutput, error)
}

// TelemetryStore persists batched station crowdsourcing telemetry chunks in a dedicated DynamoDB table with 7-day TTL.
type TelemetryStore struct {
	client    TelemetryAPI
	tableName string
}

// NewTelemetryStore creates a TelemetryStore and ensures the separate telemetry table and 7-day TTL exist.
func NewTelemetryStore(ctx context.Context, cfg config.Config) (*TelemetryStore, error) {
	ddbClient, err := newDynamoDBClient(ctx, cfg)
	if err != nil {
		return nil, err
	}

	store := NewTelemetryStoreWithClient(ddbClient, cfg.DynamoDBTelemetryTable)
	if cfg.DynamoDBAutoCreate {
		if err := store.EnsureTable(ctx); err != nil {
			return nil, err
		}
	}
	return store, nil
}

// NewTelemetryStoreWithClient wraps an existing DynamoDB client (useful for tests).
func NewTelemetryStoreWithClient(client TelemetryAPI, tableName string) *TelemetryStore {
	if strings.TrimSpace(tableName) == "" {
		tableName = "fogmode_station_telemetry"
	}
	return &TelemetryStore{
		client:    client,
		tableName: tableName,
	}
}

// EnsureTable creates the dedicated telemetry table (if missing) and enables 7-day TTL on `expires_at`.
func (s *TelemetryStore) EnsureTable(ctx context.Context) error {
	_, err := s.client.DescribeTable(ctx, &dynamodb.DescribeTableInput{
		TableName: aws.String(s.tableName),
	})
	if err != nil {
		var notFound *types.ResourceNotFoundException
		if !errors.As(err, &notFound) {
			return fmt.Errorf("dynamodb DescribeTable(%s) failed: %w", s.tableName, err)
		}

		_, err = s.client.CreateTable(ctx, &dynamodb.CreateTableInput{
			TableName: aws.String(s.tableName),
			AttributeDefinitions: []types.AttributeDefinition{
				{
					AttributeName: aws.String("station_date_key"),
					AttributeType: types.ScalarAttributeTypeS,
				},
				{
					AttributeName: aws.String("chunk_id"),
					AttributeType: types.ScalarAttributeTypeS,
				},
			},
			KeySchema: []types.KeySchemaElement{
				{
					AttributeName: aws.String("station_date_key"),
					KeyType:       types.KeyTypeHash,
				},
				{
					AttributeName: aws.String("chunk_id"),
					KeyType:       types.KeyTypeRange,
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

		if err := waitForTableActive(ctx, s.client, s.tableName); err != nil {
			return err
		}
	}

	return s.ensureTTL(ctx)
}

func (s *TelemetryStore) ensureTTL(ctx context.Context) error {
	desc, err := s.client.DescribeTimeToLive(ctx, &dynamodb.DescribeTimeToLiveInput{
		TableName: aws.String(s.tableName),
	})
	if err == nil && desc.TimeToLiveDescription != nil {
		status := desc.TimeToLiveDescription.TimeToLiveStatus
		if status == types.TimeToLiveStatusEnabled || status == types.TimeToLiveStatusEnabling {
			return nil
		}
	}

	_, err = s.client.UpdateTimeToLive(ctx, &dynamodb.UpdateTimeToLiveInput{
		TableName: aws.String(s.tableName),
		TimeToLiveSpecification: &types.TimeToLiveSpecification{
			AttributeName: aws.String("expires_at"),
			Enabled:       aws.Bool(true),
		},
	})
	if err != nil {
		return fmt.Errorf("dynamodb UpdateTimeToLive(%s) failed: %w", s.tableName, err)
	}
	return nil
}

func (s *TelemetryStore) SaveTelemetryChunk(ctx context.Context, chunk domain.StationTelemetryChunk) (domain.StationTelemetryChunk, error) {
	normalized, err := chunk.Normalize(time.Now().UTC())
	if err != nil {
		return domain.StationTelemetryChunk{}, err
	}

	item, err := attributevalue.MarshalMap(normalized)
	if err != nil {
		return domain.StationTelemetryChunk{}, fmt.Errorf("dynamodb marshal telemetry chunk: %w", err)
	}

	if _, err := s.client.PutItem(ctx, &dynamodb.PutItemInput{
		TableName: aws.String(s.tableName),
		Item:      item,
	}); err != nil {
		return domain.StationTelemetryChunk{}, fmt.Errorf("dynamodb PutItem(%s): %w", s.tableName, err)
	}

	return normalized, nil
}

func (s *TelemetryStore) ListStationTelemetry(ctx context.Context, stationCode, date string, limit int) ([]domain.StationTelemetryChunk, error) {
	code := strings.ToUpper(strings.TrimSpace(stationCode))
	if code == "" {
		return nil, errors.New("station_code is required")
	}
	if strings.TrimSpace(date) == "" {
		date = time.Now().UTC().Format("2006-01-02")
	}
	if limit <= 0 || limit > 200 {
		limit = 50
	}

	pk := fmt.Sprintf("%s#%s", code, date)
	nowUnix := time.Now().UTC().Unix()

	out, err := s.client.Query(ctx, &dynamodb.QueryInput{
		TableName:              aws.String(s.tableName),
		KeyConditionExpression: aws.String("station_date_key = :pk"),
		ExpressionAttributeValues: map[string]types.AttributeValue{
			":pk": &types.AttributeValueMemberS{Value: pk},
		},
		ScanIndexForward: aws.Bool(false),
		Limit:            aws.Int32(int32(limit)),
	})
	if err != nil {
		return nil, fmt.Errorf("dynamodb Query(%s): %w", s.tableName, err)
	}

	var raw []domain.StationTelemetryChunk
	if err := attributevalue.UnmarshalListOfMaps(out.Items, &raw); err != nil {
		return nil, fmt.Errorf("dynamodb unmarshal telemetry: %w", err)
	}

	// Filter out any rows already past TTL awaiting asynchronous DynamoDB sweep.
	chunks := make([]domain.StationTelemetryChunk, 0, len(raw))
	for _, ch := range raw {
		if ch.ExpiresAt > 0 && ch.ExpiresAt <= nowUnix {
			continue
		}
		chunks = append(chunks, ch)
	}
	return chunks, nil
}
