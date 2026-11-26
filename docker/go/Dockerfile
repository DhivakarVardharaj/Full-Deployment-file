FROM golang:1.24-alpine AS builder
WORKDIR /app
COPY app/go.mod app/go.sum* ./
RUN go mod download
COPY app/ .
RUN CGO_ENABLED=0 GOOS=linux go build -o server .

FROM alpine:3.21
WORKDIR /app
RUN adduser -D -u 10001 appuser
COPY --from=builder /app/server .
USER 10001
EXPOSE 8080
ENTRYPOINT ["./server"]
