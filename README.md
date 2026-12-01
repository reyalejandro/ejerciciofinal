# Pipeline CI/CD: Jenkins, Maven, Docker y AWS EC2

Ejercicio final del bootcamp DevOps de Tsoft (diciembre de 2021). Un pipeline de Jenkins compila una app Java, la prueba, la empaqueta en una imagen Docker, la sube a un registry privado y la despliega en otra instancia EC2.

> **English summary.** Final project of Tsoft's DevOps bootcamp (Dec 2021). A Jenkins pipeline builds a Java app with Maven inside a container, runs its unit tests, packages it as a Docker image, pushes it to a private registry on AWS EC2 and deploys it to a second EC2 instance over SSH with docker-compose.

## Flujo

```mermaid
flowchart LR
  A[Git push] --> B[Jenkins]
  subgraph Pipeline
    B --> C["Build<br/>Maven en contenedor<br/>maven:3-alpine"]
    C --> D["Imagen Docker<br/>openjdk:8-jre-alpine"]
    D --> E["Test<br/>mvn test"]
    E --> F["Push<br/>registry privado :5000"]
    F --> G["Deploy<br/>scp + ssh"]
  end
  F -.-> R[(Registry en EC2)]
  G --> S["Servidor EC2<br/>docker-compose up -d"]
  R -.pull.-> S
```

## Paso a paso

| Etapa | Archivo | Qué hace |
|---|---|---|
| Build | [`jenkins/build/mvn.sh`](jenkins/build/mvn.sh) | Corre Maven **dentro de un contenedor** `maven:3-alpine`, con el repositorio `~/.m2` montado como volumen para no bajar las dependencias en cada build. El agente de Jenkins no necesita Maven ni Java instalados. |
| Imagen | [`jenkins/build/build.sh`](jenkins/build/build.sh), [`dockerfile-java`](jenkins/build/dockerfile-java), [`docker-compose-build.yml`](jenkins/build/docker-compose-build.yml) | Copia el `.jar` y arma la imagen `app:$BUILD_TAG` sobre una base con sólo el JRE. |
| Test | [`jenkins/test/test.sh`](jenkins/test/test.sh) | `mvn test` en el mismo contenedor de Maven: las pruebas JUnit de [`java-app`](java-app). |
| Push | [`jenkins/push/push.sh`](jenkins/push/push.sh) | Etiqueta la imagen con el número de build de Jenkins y la sube al registry privado. |
| Deploy | [`jenkins/deploy/deploy.sh`](jenkins/deploy/deploy.sh), [`publish`](jenkins/deploy/publish) | Copia por `scp` un archivo con el nombre y el tag de la imagen, y un script; por `ssh` lo ejecuta en el servidor, que levanta la versión nueva con `docker-compose up -d`. |

El orquestador es el [`jenkinsfile`](jenkinsfile) declarativo, con un stage por etapa:

```groovy
stage('Build')  { steps { sh './jenkins/build/mvn.sh mvn -B -DskipTests clean package'; sh './jenkins/build/build.sh' } }
stage('Test')   { steps { sh './jenkins/test/test.sh mvn test' } }
stage('Push')   { steps { sh './jenkins/push/push.sh' } }
stage('Deploy') { steps { sh './jenkins/deploy/deploy.sh' } }
```

Los hosts reales se reemplazaron por `registry.example.com` y `app-server.example.com`.

## Qué conocimientos DevOps muestra

- **CI/CD de punta a punta:** build, prueba, artefacto, publicación y despliegue en un solo pipeline.
- **Builds reproducibles en contenedores:** la herramienta de build corre en una imagen fija, no en el agente.
- **Caché de dependencias** con un volumen de `~/.m2`.
- **Imagen de ejecución liviana:** sólo el JRE, sin Maven ni el JDK.
- **Versionado del artefacto** con el número de build (`$BUILD_TAG`) y **registry privado**.
- **Despliegue remoto** por SSH con docker-compose en AWS EC2.

## Qué cambiaría hoy

Es un ejercicio de 2021 y lo dejo como estaba. Con lo que sé hoy:

1. **Credenciales:** la clave SSH vivía en un archivo del agente. Hoy va en el almacén de credenciales de Jenkins y se usa con `sshagent`.
2. **Permisos:** sacaría el `chmod -R 777` del stage Build.
3. **Registry:** con TLS y usuario, no un registry abierto en el puerto 5000.
4. **Imagen:** `openjdk:8` está discontinuada; usaría `eclipse-temurin` con un usuario no root y un `HEALTHCHECK`.
5. **Tag inmutable:** el hash del commit en vez del número de build, y desplegar exactamente la imagen probada.
6. **Orden:** probar antes de construir la imagen, para no publicar algo que no pasó las pruebas.

Propuesta, no ejecutada en este repo:

```groovy
stage('Deploy') {
  steps {
    sshagent(credentials: ['deploy-ec2']) {
      sh 'ssh ubuntu@app-server.example.com "IMAGE=app TAG=${GIT_COMMIT} docker compose up -d"'
    }
  }
}
```
