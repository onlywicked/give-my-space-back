.DEFAULT_GOAL := help
.PHONY: help build app debug-app dmg release run test fuzz rules notes format lint analyze check snapshots clean

help: ## Show the targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-11s %s\n", $$1, $$2}'

build: ## Build every module and the gmsb tool
	swift build

app: ## Build build/GiveMySpaceBack.app (release)
	./scripts/build-app.sh

debug-app: ## Build build/GiveMySpaceBack.app (debug)
	./scripts/build-app.sh debug

dmg: app ## Package the app as build/GiveMySpaceBack-<version>.dmg
	./scripts/make-dmg.sh

release: ## Sign, notarize and publish the version in Info.plist (docs/releasing.md)
	./scripts/release.sh

run: app ## Build the app and open it
	open build/GiveMySpaceBack.app

test: ## Run the unit, fuzz and monkey tests
	swift test

fuzz: ## Run the fuzz tests longer (FUZZ=50000 by default)
	GMSB_FUZZ=$${FUZZ:-50000} swift test --filter Fuzz

rules: ## Lint the rules and run every rule's fixtures
	swift run gmsb rules lint rules
	swift run gmsb rules test rules

notes: ## Lint Disk Map's folder notes
	swift run gmsb notes lint notes

format: ## Format every Swift file in place
	./scripts/format.sh

lint: ## swift-format and SwiftLint
	./scripts/lint.sh

analyze: ## Unused imports and declarations (a full build, slower)
	./scripts/analyze.sh

check: lint analyze test rules notes ## Everything to check before a pull request

snapshots: ## Render every screen to build/snapshots without opening a window
	swift run Snapshots build/snapshots

clean: ## Remove build output
	swift package clean
	rm -rf build
