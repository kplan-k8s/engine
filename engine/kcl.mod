[package]
name = "engine"
edition = "v0.13.1"
version = "0.1.25"
description = "KPlan (reference) engine - emit Kubernetes resources"

[dependencies]
k8s = "1.35"
schema = { path = "../schema" }
