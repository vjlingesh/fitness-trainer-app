# Fitness trainer: one YAML catalog -> plan.json for the iOS and Android apps.

.PHONY: all site render open test install clean export secrets ios ios-test ios-test-live \
	android-export bodymesh-export android-test android-install lint format hooks

# The catalog both apps are built from. Defaults to the bundled example; point it at your own,
# e.g. `make export CATALOG=private/catalog`.
CATALOG ?= src/fitness_trainer/catalog

# The Android toolchain. `?=` so a shell that already has these set wins. Adjust the paths to
# wherever your JDK 17 and Android SDK live (these are Homebrew's defaults on Apple Silicon).
JAVA_HOME ?= /opt/homebrew/opt/openjdk@17
ANDROID_HOME ?= /opt/homebrew/share/android-commandlinetools
ANDROID_SDK_ROOT ?= $(ANDROID_HOME)
ADB := $(ANDROID_HOME)/platform-tools/adb
export JAVA_HOME
export ANDROID_HOME
export ANDROID_SDK_ROOT

all: site        ## default: build the HTML page

install: hooks   ## install dependencies and the git hooks
	poetry install

PY_SRC := src tests tools

# --strict so a warning fails too. SwiftLint's thresholds in .swiftlint.yml are already set
# just above what the code does today, so anything it reports is new — treating that as
# advisory is how the "existing code passes because nobody touched it" backlog starts.
lint:            ## ruff + SwiftLint + ktlint, checks only, no writes
	poetry run ruff check $(PY_SRC)
	poetry run ruff format --check $(PY_SRC)
	swiftlint lint --quiet --strict
	cd android && ./gradlew --quiet ktlintCheck

format:          ## apply ruff's, SwiftLint's and ktlint's fixes
	poetry run ruff check --fix $(PY_SRC)
	poetry run ruff format $(PY_SRC)
	swiftlint --fix --quiet
	cd android && ./gradlew --quiet ktlintFormat

# Symlinked, not copied, so editing tools/hooks/pre-commit takes effect without re-running
# this. .git/hooks is not versioned, which is why the hook itself lives under tools/.
hooks:           ## install the repo's git hooks into .git/hooks
	@ln -sf ../../tools/hooks/pre-commit .git/hooks/pre-commit
	@chmod +x tools/hooks/pre-commit
	@echo "pre-commit hook installed."

render:          ## regenerate markdown plans from the YAML
	poetry run plan render

site:            ## regenerate markdown + build site/index.html
	poetry run plan site

open: site       ## build the page and open it in the browser
	open site/index.html

export:          ## write plan.json for both apps from CATALOG
	poetry run plan export --target ios --catalog $(CATALOG)
	poetry run plan export --target android --catalog $(CATALOG)

android-export:  ## write only the Android app's plan.json from CATALOG
	poetry run plan export --target android --catalog $(CATALOG)

bodymesh-export: ## copy the 3D body model and its web shell into the iOS bundle
	mkdir -p ios/FitnessTrainer/Resources/bodymesh
	cp src/fitness_trainer/bodymesh/body.glb ios/FitnessTrainer/Resources/bodymesh/
	cp -R src/fitness_trainer/bodymesh/web/. ios/FitnessTrainer/Resources/bodymesh/

secrets:         ## carry the OpenRouter key from .env into both apps' generated source
	python3 tools/make_secrets.py

ios: export secrets  ## regenerate plan.json and open the app in Xcode
	open ios/FitnessTrainer.xcodeproj

ios-test: export secrets ## run the app's Swift tests on the simulator
	cd ios && xcodebuild test -scheme FitnessTrainer \
		-destination 'platform=iOS Simulator,name=iPhone 17' -quiet \
		-skip-testing:FitnessTrainerTests/OpenRouterLiveTests

# Real calls to OpenRouter. Needs network and spends a slice of the day's free allowance,
# which is why it isn't part of `ios-test`. Run it when a model id changes, or when the
# free-model list is worth re-checking.
ios-test-live: export secrets ## run the live OpenRouter tests only
	cd ios && xcodebuild test -scheme FitnessTrainer \
		-destination 'platform=iOS Simulator,name=iPhone 17' -quiet \
		-only-testing:FitnessTrainerTests/OpenRouterLiveTests

android-test: android-export secrets ## run the Android app's JVM unit tests
	cd android && ./gradlew testDebugUnitTest

android-install: android-export secrets ## build and install on the attached Android phone
	@if [ -z "$$ANDROID_SERIAL" ] && [ "$$($(ADB) devices | grep -cw device)" -gt 1 ]; then \
		echo "More than one device is attached:"; \
		$(ADB) devices | grep -w device | sed 's/^/  /'; \
		echo "Close the emulator, or pick one:  ANDROID_SERIAL=<serial> make android-install"; \
		exit 1; \
	fi
	@if [ "$$($(ADB) devices | grep -cw device)" -eq 0 ]; then \
		echo "No device. Plug the phone in with a data cable, accept the USB-debugging"; \
		echo "prompt on screen, then check it appears:  $(ADB) devices"; \
		exit 1; \
	fi
	cd android && ./gradlew installDebug

test:            ## run the pipeline's Python tests
	poetry run pytest -q

clean:           ## remove generated HTML
	rm -rf site
