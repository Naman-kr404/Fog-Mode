package config

import (
	"bufio"
	"os"
	"strconv"
	"strings"
	"time"
)

// Config holds runtime configuration for the Fog Mode backend server.
type Config struct {
	Port            string
	StorageMode     string // "memory" or "postgres"
	LayoutStorage   string // "auto", "dynamodb", "memory", or "postgres"
	CacheMode       string // "memory" or "redis"
	DatabaseURL     string
	RedisAddr       string
	RedisPassword   string
	RedisDB         int
	MonitorInterval time.Duration
	CORSOrigin      string

	AWSRegion              string
	AWSAccessKeyID         string
	AWSSecretAccessKey     string
	AWSSessionToken        string
	DynamoDBLayoutsTable        string
	DynamoDBTelemetryTable      string
	DynamoDBNavLayoutsTable     string
	DynamoDBCrowdsourcedMapTable string
	DynamoDBEndpoint            string
	DynamoDBAutoCreate          bool
}

// Load reads .env (checking cwd and backend/.env) and environment variables with sensible local defaults.
func Load() Config {
	for _, candidate := range []string{".env", "backend/.env", "../.env", "../../.env", "../../../.env"} {
		if loadDotEnv(candidate) {
			break
		}
	}

	intervalSec := getEnvInt("MONITOR_INTERVAL_SECONDS", 5)
	return Config{
		Port:            getEnv("PORT", "8080"),
		StorageMode:     getEnv("STORAGE_MODE", "memory"),
		LayoutStorage:   strings.ToLower(getEnv("LAYOUT_STORAGE", "auto")),
		CacheMode:       getEnv("CACHE_MODE", "memory"),
		DatabaseURL:     getEnv("DATABASE_URL", "postgres://fogmode:fogmode@localhost:5432/fogmode?sslmode=disable"),
		RedisAddr:       getEnv("REDIS_ADDR", "localhost:6379"),
		RedisPassword:   getEnv("REDIS_PASSWORD", ""),
		RedisDB:         getEnvInt("REDIS_DB", 0),
		MonitorInterval: time.Duration(intervalSec) * time.Second,
		CORSOrigin:      getEnv("CORS_ORIGIN", "*"),

		AWSRegion:              getEnv("AWS_REGION", "ap-south-1"),
		AWSAccessKeyID:         os.Getenv("AWS_ACCESS_KEY_ID"),
		AWSSecretAccessKey:     os.Getenv("AWS_SECRET_ACCESS_KEY"),
		AWSSessionToken:        os.Getenv("AWS_SESSION_TOKEN"),
		DynamoDBLayoutsTable:         getEnv("DYNAMODB_LAYOUTS_TABLE", "fogmode_station_layouts"),
		DynamoDBTelemetryTable:       getEnv("DYNAMODB_TELEMETRY_TABLE", "fogmode_station_telemetry"),
		DynamoDBNavLayoutsTable:      getEnv("DYNAMODB_NAV_LAYOUTS_TABLE", "station_layouts"),
		DynamoDBCrowdsourcedMapTable: getEnv("DYNAMODB_CROWDSOURCED_MAP_TABLE", "crowdsourced_map"),
		DynamoDBEndpoint:             os.Getenv("DYNAMODB_ENDPOINT"),
		DynamoDBAutoCreate:           getEnvBool("DYNAMODB_AUTO_CREATE_TABLE", true),
	}
}

func loadDotEnv(path string) bool {
	f, err := os.Open(path)
	if err != nil {
		return false
	}
	defer f.Close()

	scanner := bufio.NewScanner(f)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		k, v, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		key := strings.TrimSpace(k)
		val := strings.Trim(strings.TrimSpace(v), `"'`)
		if key != "" && os.Getenv(key) == "" {
			_ = os.Setenv(key, val)
		}
	}
	return true
}

func getEnv(key, fallback string) string {
	if val := os.Getenv(key); val != "" {
		return val
	}
	return fallback
}

func getEnvInt(key string, fallback int) int {
	val := os.Getenv(key)
	if val == "" {
		return fallback
	}
	parsed, err := strconv.Atoi(val)
	if err != nil {
		return fallback
	}
	return parsed
}

func getEnvBool(key string, fallback bool) bool {
	val := strings.TrimSpace(strings.ToLower(os.Getenv(key)))
	if val == "" {
		return fallback
	}
	return val == "true" || val == "1" || val == "yes"
}
