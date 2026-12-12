.PHONY: lint format format-check test analyze

DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer

lint:
	DEVELOPER_DIR=$(DEVELOPER_DIR) swiftlint --strict

format:
	swiftformat .

format-check:
	swiftformat --lint .

test:
	DEVELOPER_DIR=$(DEVELOPER_DIR) xcodebuild test -project Monorama.xcodeproj -scheme Monorama -destination 'platform=macOS'

analyze:
	DEVELOPER_DIR=$(DEVELOPER_DIR) xcodebuild analyze -project Monorama.xcodeproj -scheme Monorama -destination 'platform=macOS'
