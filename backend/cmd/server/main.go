package main

import (
	"context"
	"errors"
	"net/http"
	"os/signal"
	"syscall"
	"time"

	"fogmode/internal/api"
	"fogmode/internal/cache"
	"fogmode/internal/config"
	"fogmode/internal/domain"
	"fogmode/internal/ntes"
	ddbstore "fogmode/internal/repository/dynamodb"
	"fogmode/internal/repository/memory"
	pgstore "fogmode/internal/repository/postgres"
	"fogmode/internal/risk"
	"fogmode/internal/service"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/redis/go-redis/v9"
	"go.uber.org/zap"
)

type stationRepoWithLayoutOverride struct {
	domain.StationRepository
	layouts domain.StationLayoutStore
}

func (s *stationRepoWithLayoutOverride) ListStationLayouts(ctx context.Context) ([]domain.StationLayout, error) {
	return s.layouts.ListStationLayouts(ctx)
}

func (s *stationRepoWithLayoutOverride) GetStationLayout(ctx context.Context, stationCode string) (domain.StationLayout, bool, error) {
	return s.layouts.GetStationLayout(ctx, stationCode)
}

func (s *stationRepoWithLayoutOverride) SaveStationLayout(ctx context.Context, layout domain.StationLayout) (domain.StationLayout, error) {
	return s.layouts.SaveStationLayout(ctx, layout)
}

func main() {
	logger, _ := zap.NewProduction()
	defer func() { _ = logger.Sync() }()

	cfg := config.Load()

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	var (
		journeyRepo domain.JourneyRepository
		stationRepo domain.StationRepository
		riskRepo    domain.RiskRepository
		statusCache domain.StatusCache
	)

	memStore := memory.NewStore()

	if cfg.StorageMode == "postgres" {
		pool, err := pgxpool.New(ctx, cfg.DatabaseURL)
		if err != nil {
			logger.Fatal("failed to connect to PostgreSQL", zap.Error(err))
		}
		defer pool.Close()
		if err := pool.Ping(ctx); err != nil {
			logger.Fatal("PostgreSQL ping failed", zap.Error(err))
		}
		pg := pgstore.NewStore(pool)
		journeyRepo = pg
		stationRepo = pg
		riskRepo = pg
		logger.Info("using PostgreSQL storage backend")
	} else {
		journeyRepo = memStore
		stationRepo = memStore
		riskRepo = memStore
		logger.Info("using in-memory storage backend")
	}

	useDynamoDB := cfg.LayoutStorage == "dynamodb" ||
		(cfg.LayoutStorage == "auto" &&
			((cfg.AWSAccessKeyID != "" && cfg.AWSSecretAccessKey != "") || cfg.DynamoDBEndpoint != ""))

	layoutStorageMode := cfg.StorageMode
	var telemetryStore domain.TelemetryStore = memStore
	telemetryStorageMode := cfg.StorageMode
	var navLayoutStore domain.NavigationLayoutStore = memStore
	navStorageMode := cfg.StorageMode
	var crowdsourcedMapStore domain.StationLayoutStore = memStore.CrowdsourcedMapStore()
	crowdsourcedMapStorageMode := cfg.StorageMode
	if useDynamoDB {
		ddbLayouts, err := ddbstore.NewLayoutStore(ctx, cfg)
		if err != nil {
			logger.Fatal("failed to initialize AWS DynamoDB station layout store", zap.Error(err))
		}
		stationRepo = &stationRepoWithLayoutOverride{
			StationRepository: stationRepo,
			layouts:           ddbLayouts,
		}
		layoutStorageMode = "dynamodb:" + cfg.DynamoDBLayoutsTable
		logger.Info("using AWS DynamoDB for station platform maps",
			zap.String("table", cfg.DynamoDBLayoutsTable),
			zap.String("region", cfg.AWSRegion),
		)

		ddbTelemetry, err := ddbstore.NewTelemetryStore(ctx, cfg)
		if err != nil {
			logger.Fatal("failed to initialize AWS DynamoDB station telemetry store", zap.Error(err))
		}
		telemetryStore = ddbTelemetry
		telemetryStorageMode = "dynamodb:" + cfg.DynamoDBTelemetryTable
		logger.Info("using AWS DynamoDB for station crowdsourcing telemetry (7-day TTL)",
			zap.String("table", cfg.DynamoDBTelemetryTable),
			zap.String("region", cfg.AWSRegion),
		)

		ddbNav, err := ddbstore.NewNavigationStore(ctx, cfg)
		if err != nil {
			logger.Fatal("failed to initialize AWS DynamoDB station navigation store", zap.Error(err))
		}
		navLayoutStore = ddbNav
		navStorageMode = "dynamodb:" + cfg.DynamoDBNavLayoutsTable
		logger.Info("using AWS DynamoDB for crowdsourced station navigation graphs",
			zap.String("table", cfg.DynamoDBNavLayoutsTable),
			zap.String("region", cfg.AWSRegion),
		)

		ddbCrowdsourced, err := ddbstore.NewCrowdsourcedMapStore(ctx, cfg)
		if err != nil {
			logger.Fatal("failed to initialize AWS DynamoDB crowdsourced_map store", zap.Error(err))
		}
		crowdsourcedMapStore = ddbCrowdsourced
		crowdsourcedMapStorageMode = "dynamodb:" + cfg.DynamoDBCrowdsourcedMapTable
		logger.Info("using AWS DynamoDB for crowdsourced coordinate station maps",
			zap.String("table", cfg.DynamoDBCrowdsourcedMapTable),
			zap.String("region", cfg.AWSRegion),
		)
	} else {
		logger.Info("using local station layout store", zap.String("mode", cfg.StorageMode))
	}

	if cfg.CacheMode == "redis" {
		rdb := redis.NewClient(&redis.Options{
			Addr:     cfg.RedisAddr,
			Password: cfg.RedisPassword,
			DB:       cfg.RedisDB,
		})
		if err := rdb.Ping(ctx).Err(); err != nil {
			logger.Fatal("Redis ping failed", zap.Error(err))
		}
		defer func() { _ = rdb.Close() }()
		statusCache = cache.NewRedisCache(rdb)
		logger.Info("using Redis status cache", zap.String("addr", cfg.RedisAddr))
	} else {
		statusCache = cache.NewMemoryCache()
		logger.Info("using in-memory status cache")
	}

	riskEngine := risk.NewEngine()
	notifier := service.NewNotificationService(riskRepo)
	ntesService := service.NewNTESService(ntes.NewClient())
	journeyService := service.NewJourneyService(
		journeyRepo,
		stationRepo,
		riskRepo,
		statusCache,
		riskEngine,
		notifier,
	)

	handler := api.NewHandler(journeyService, notifier, ntesService, layoutStorageMode).
		WithTelemetry(telemetryStore, telemetryStorageMode).
		WithNavigationLayouts(navLayoutStore, navStorageMode).
		WithCrowdsourcedMaps(crowdsourcedMapStore, crowdsourcedMapStorageMode)
	router := api.NewRouter(handler, cfg.CORSOrigin, logger)

	srv := &http.Server{
		Addr:              ":" + cfg.Port,
		Handler:           router,
		ReadHeaderTimeout: 10 * time.Second,
	}

	go func() {
		logger.Info("Fog Mode backend listening", zap.String("port", cfg.Port))
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			logger.Fatal("http server error", zap.Error(err))
		}
	}()

	<-ctx.Done()
	logger.Info("shutting down Fog Mode backend...")

	shutdownCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = srv.Shutdown(shutdownCtx)
}
