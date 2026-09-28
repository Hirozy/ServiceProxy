.PHONY: all release debug clean

.DEFAULT_GOAL := release

all: release

release:
	./scripts/build-app.sh release

debug:
	./scripts/build-app.sh debug

clean:
	rm -rf .build dist
