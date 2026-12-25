.PHONY: build test icon app open dist clean

APP_NAME := EcoCore

build:
	swift build -c release

test:
	swift test

icon:
	./scripts/make-icon.sh

app:
	./scripts/build_app.sh release

open: app
	open "$(APP_NAME).app"

dist: test app

clean:
	swift package clean
	rm -rf .build "$(APP_NAME).app" dist