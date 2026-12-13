[package]
name = "tests"
edition = "v0.13.1"
version = "0.0.1"
description = "KPlan engine and schema test suite (not published)"

[dependencies]
engine = { path = "../engine" }
packages = { path = "../examples/packages" }
platform = { path = "../examples/platform" }
crs = { path = "../examples/crs" }
schema = { path = "../schema" }
