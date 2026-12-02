#!/usr/bin/env bash
# Reproduce sin AWS lo que hacían los stages Build y Test del jenkinsfile (2021).
# Requiere Docker con el plugin "docker compose". Lo usa también el CI.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "== 1/3 Maven en contenedor (maven:3-alpine): compila, corre JUnit y arma el .jar"
docker run --rm -v "$PWD/java-app":/app -w /app maven:3-alpine mvn -B package \
  -Dorg.slf4j.simpleLogger.log.org.apache.maven.cli.transfer.Slf4jMavenTransferListener=warn
# Lo que escribe Maven en la carpeta montada tiene que quedar del usuario que corre el script.
[ -O java-app/target ] || { echo "ERROR: java-app/target quedó de otro usuario (Maven corrió como root)" >&2; exit 1; }

echo "== 2/3 Imagen Docker con el dockerfile y el compose originales"
# openjdk:8-jre-alpine (la base de 2021) ya no existe en Docker Hub. Para no reescribir
# el dockerfile histórico, se le pone ese nombre localmente a su reemplazo directo.
docker pull -q eclipse-temurin:8-jre-alpine
docker tag eclipse-temurin:8-jre-alpine openjdk:8-jre-alpine
cp -f java-app/target/*.jar jenkins/build/
BUILD_TAG=local docker compose -f jenkins/build/docker-compose-build.yml build

echo "== 3/3 La imagen arranca: JRE presente y la clase compilada dentro del .jar"
docker run --rm --entrypoint sh app:local -c \
  'java -version && unzip -l /app/app.jar | grep "junit/Calculadora.class"'

echo "== Informativo: el CMD original (java -jar) no tiene clase Main que ejecutar"
docker run --rm app:local 2>&1 || true

echo "OK: tests en verde, imagen app:local construida y verificada"
