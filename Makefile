.PHONY: build app install open clean

build:
	swift build -c release

app:
	./scripts/bundle.sh

install: app
	rm -rf /Applications/Shifter.app
	cp -R dist/Shifter.app /Applications/Shifter.app
	@echo "Installato in /Applications/Shifter.app"

open: app
	open dist/Shifter.app

clean:
	swift package clean
	rm -rf .build dist
