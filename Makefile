.PHONY: build app install uninstall open clean

build:
	swift build -c release

app:
	./scripts/bundle.sh

install: app
	rm -rf /Applications/Shifter.app
	cp -R dist/Shifter.app /Applications/Shifter.app
	@echo "Installato in /Applications/Shifter.app"

uninstall:
	./scripts/uninstall.sh

open: app
	open dist/Shifter.app

clean:
	swift package clean
	rm -rf .build dist
