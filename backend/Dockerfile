FROM golang:1.25-alpine AS builder
WORKDIR /app
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -o /fogmode-server ./cmd/server

FROM alpine:3.21
WORKDIR /app
COPY --from=builder /fogmode-server /usr/local/bin/fogmode-server
EXPOSE 8080
CMD ["fogmode-server"]
