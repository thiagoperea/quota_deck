SHELL := /bin/sh

.PHONY: setup format analyze test test-core test-app run-windows run-macos run-linux \
	build-windows build-macos build-linux cli cli-install bump check-release clean installer

# Runner único cross-platform (Windows/macOS/Linux). Requer `dart` no PATH.
setup:
	dart tool/tasks.dart setup

format:
	dart tool/tasks.dart format

analyze:
	dart tool/tasks.dart analyze

test:
	dart tool/tasks.dart test

test-core:
	dart tool/tasks.dart test-core

test-app:
	dart tool/tasks.dart test-app

run-windows:
	dart tool/tasks.dart run-windows

run-macos:
	dart tool/tasks.dart run-macos

run-linux:
	dart tool/tasks.dart run-linux

build-windows:
	dart tool/tasks.dart build-windows

build-macos:
	dart tool/tasks.dart build-macos

build-linux:
	dart tool/tasks.dart build-linux

installer:
	dart tool/tasks.dart installer

cli:
	dart tool/tasks.dart cli $(ARGS)

cli-install:
	dart tool/tasks.dart cli-install

bump:
	dart tool/tasks.dart bump $(ARGS)

check-release:
	dart tool/tasks.dart check-release $(ARGS)

clean:
	dart tool/tasks.dart clean
