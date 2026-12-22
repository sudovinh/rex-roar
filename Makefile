.PHONY: help build app run icon gifs test test-app test-install lint fmt check clean
.DEFAULT_GOAL := help

help: ## List the targets
	@awk -F ':.*## ' '/^[a-z-]+:.*## / { printf "  %-14s %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

build: ## Compile the Swift package (debug)
	swift build --package-path app

app: ## Build .build/Rex Roar.app (release)
	sh scripts/build-app.sh

run: app ## Build the app and open it
	open ".build/Rex Roar.app"

icon: app ## Redraw assets/icon.png for the README
	rm -rf .build/icon.iconset
	".build/Rex Roar.app/Contents/MacOS/RexRoar" --icon .build/icon.iconset
	cp .build/icon.iconset/icon_256x256.png assets/icon.png

gifs: app ## Redraw the README animations in assets/
	".build/Rex Roar.app/Contents/MacOS/RexRoar" --gifs assets

test: ## Run the Lua specs
	busted

test-app: ## Run the Swift tests
	swift test --package-path app

test-install: ## Run the shell script tests
	sh spec/install_test.sh
	sh spec/roar_status_test.sh
	sh spec/roar_list_test.sh
	sh spec/roar_usage_test.sh
	sh spec/next_version_test.sh
	sh spec/sign_app_test.sh
	sh spec/deploy_key_test.sh

lint: ## Lint Lua and shell, check Lua formatting
	luacheck .
	stylua --check .
	shellcheck -S warning install.sh uninstall.sh scripts/*.sh bin/roar-status bin/roar-usage bin/roar-list spec/*.sh

fmt: ## Format Lua
	stylua .

check: lint test test-app test-install ## Everything CI runs

clean: ## Delete build output
	rm -rf .build app/.build
