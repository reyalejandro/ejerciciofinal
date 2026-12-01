#!/bin/bash
# Generamos
echo app > /tmp/.auth
echo $BUILD_TAG >> /tmp/.auth

# Transifere el archivo
scp -i /tmp/tf_pipeline/class_key.pem /tmp/.auth ubuntu@ec2-host.example.com:/tmp/.auth
scp -i /tmp/tf_pipeline/class_key.pem /tmp/jenkins/deploy/publish ubuntu@ec2-host.example.com:/tmp/publish
ssh -i /tmp/tf_pipeline/class_key.pem ubuntu@ec2-host.example.com /tmp/publish
