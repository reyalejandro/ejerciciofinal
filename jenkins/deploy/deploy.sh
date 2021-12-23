#!/bin/bash
# Generamos
echo app > /tmp/.auth
echo $BUILD_TAG >> /tmp/.auth

# Transifere el archivo
scp -i /tmp/tf_pipeline/class_key.pem /tmp/.auth ubuntu@app-server.example.com:/tmp/.auth
scp -i /tmp/tf_pipeline/class_key.pem /tmp/jenkins/deploy/publish ubuntu@app-server.example.com:/tmp/publish
ssh -i /tmp/tf_pipeline/class_key.pem ubuntu@app-server.example.com /tmp/publish

