.PHONY: build run clean

PORT ?= 6970
BIN := $(CURDIR)/bin

build:
	go build -o $(BIN)/cck-daemon .

run: build
	PORT=$(PORT) $(BIN)/cck-daemon

clean:
	rm -rf $(BIN)
