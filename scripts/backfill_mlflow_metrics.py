import json

import jsonlines

import mlflow
from mlflow import MlflowClient

# Read model params
print("Reading hyperparameters")
with open("config/model_params.json", "r") as param_file:
    model_params = json.load(param_file)

# Read experiments JSONL
print("Reading model metrics")
model_metrics = {}
with jsonlines.open("log/experiments.jsonl", "r") as reader:
    for record in reader:
        if record["timestamp"].startswith("20261110"):
            model_metrics[record["model"]] = record["metrics"]


mlflow.set_tracking_uri("sqlite:///mlflow/mlflow.db")

client = MlflowClient()

for version in client.search_model_versions():
    print(f"Updating model {version.name}, version {version.version}")
    params = model_params[version.name]
    metrics = model_metrics[version.name]

    for param in params:
        print(f"Adding tag {param}, value {params[param]}")
        client.set_model_version_tag(version.name, version.version, param, params[param])

    for metric in metrics:
        print(f"Adding tag {metric}, value {metrics[metric]}")
        client.set_model_version_tag(version.name, version.version, metric, metrics[metric])

print("Metric/parameter backfill job complete")
