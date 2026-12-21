.PHONY: build test package install clean
build:
	./build.sh
test: build
	./Tests/smoke.sh
package: test
	./tools/package.sh
install: test
	./tools/install.sh
clean:
	rm -rf .build.noindex .dist.noindex
