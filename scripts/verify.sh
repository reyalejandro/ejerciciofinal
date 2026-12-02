#!/usr/bin/env bash
# Reproduce sin AWS lo que hacían los stages Build y Test del jenkinsfile (2021).
# Requiere Docker con el plugin "docker compose". Lo usa también el CI.
set -euo pipefail
cd "$(dirname "$0")/.."

# maven:3-alpine (la de 2021) está deprecada, y su par actual con JDK 8 en Alpine falló en el CI el
# handshake TLS con Maven Central. Se usa la de JDK 17, fijada por digest; el pom compila para Java 8.
MAVEN_IMAGE=maven:3.9.16-eclipse-temurin-17-alpine@sha256:b7c8d7298dbabbe750441736cd99a1d120a58083d5af8d2bd75a1624cfdd8f3a
# openjdk:8-jre-alpine (la base del dockerfile de 2021) ya no existe en Docker Hub.
JRE_IMAGE=eclipse-temurin:8-jre-alpine@sha256:92c08da6dd529a45c4f1a215460ba77f9c8e788df118d79c998963f0440af06f

echo "== 1/3 Maven en contenedor (${MAVEN_IMAGE%@*}, como tu usuario): compila, corre JUnit y arma el .jar"
# Las dependencias quedan en tu ~/.m2/repository (como el mvn.sh de 2021); se crea antes para que no lo cree root.
M2_REPO="$HOME/.m2/repository"
mkdir -p "$M2_REPO"
docker run --rm --user "$(id -u):$(id -g)" -e MAVEN_CONFIG=/tmp/.m2 \
  -v "$PWD/java-app":/app -v "$M2_REPO":/m2repo -w /app "$MAVEN_IMAGE" \
  mvn -B -Duser.home=/tmp -Dmaven.repo.local=/m2repo -Daether.connector.http.retryHandler.count=5 package \
  -Dorg.slf4j.simpleLogger.log.org.apache.maven.cli.transfer.Slf4jMavenTransferListener=warn
# Lo que escribe Maven en la carpeta montada tiene que quedar del usuario que corre el script.
[ -O java-app/target ] || { echo "ERROR: java-app/target quedó de otro usuario (Maven corrió como root)" >&2; exit 1; }

echo "== 2/3 Imagen Docker con el dockerfile y el compose originales"
# Sin tocar el dockerfile histórico ni retaguear imágenes en tu Docker: un build context
# con nombre reemplaza openjdk:8-jre-alpine por eclipse-temurin sólo en este build.
cp -f java-app/target/*.jar jenkins/build/
BUILD_TAG=local docker compose -f jenkins/build/docker-compose-build.yml -f - build <<YAML
services:
  app:
    build:
      additional_contexts:
        "openjdk:8-jre-alpine": docker-image://$JRE_IMAGE
YAML

echo "== 3/3 La imagen arranca: JRE presente y la clase compilada dentro del .jar"
docker run --rm --entrypoint sh app:local -c \
  'java -version && unzip -l /app/app.jar | grep -o "junit/Calculadora.class"'

echo "== Informativo: el CMD original (java -jar) no tiene clase Main que ejecutar"
docker run --rm app:local 2>&1 || true

echo "OK: tests en verde, imagen app:local construida y verificada"
