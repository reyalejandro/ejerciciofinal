# jenkins-docker-ec2-pipeline

[![CI](https://github.com/reyalejandro/jenkins-docker-ec2-pipeline/actions/workflows/ci.yml/badge.svg)](https://github.com/reyalejandro/jenkins-docker-ec2-pipeline/actions/workflows/ci.yml)
[![Pages](https://github.com/reyalejandro/jenkins-docker-ec2-pipeline/actions/workflows/pages.yml/badge.svg)](https://reyalejandro.github.io/jenkins-docker-ec2-pipeline/)

> **English summary.** Final project of Tsoft's DevOps bootcamp (December 2021). A declarative Jenkins pipeline builds a Java app with Maven inside a container, runs its JUnit tests, packages it as a Docker image, pushes it to a private registry on AWS EC2 and deploys it to a second EC2 instance over SSH with docker-compose. The 2021 code is kept as it was. In December 2026 I added a GitHub Actions workflow and one script (`scripts/verify.sh`) that reproduce the parts that do not need AWS: Maven tests and packaging in the same `maven:3-alpine` container, and the Docker image built from the original Dockerfile and compose file. Live page with the latest real test report: **https://reyalejandro.github.io/jenkins-docker-ec2-pipeline/**

Ejercicio final del bootcamp DevOps de Tsoft (diciembre de 2021). El repositorio se llamaba `ejerciciofinal`.

## Qué resuelve

Llevar un cambio de código a un servidor sin pasos manuales: cada build de Jenkins compila la app Java, corre sus pruebas, arma una imagen Docker versionada con el número de build, la sube a un registry privado y la despliega en otra instancia EC2. El agente de Jenkins no necesita Java ni Maven instalados, porque el build corre dentro de un contenedor.

## Flujo

```mermaid
flowchart LR
  A[Git push] --> B[Jenkins]
  subgraph Pipeline["jenkinsfile (2021)"]
    B --> C["Build<br/>Maven en contenedor<br/>maven:3-alpine"]
    C --> D["Imagen Docker<br/>openjdk:8-jre-alpine"]
    D --> E["Test<br/>mvn test"]
    E --> F["Push<br/>registry privado :5000"]
    F --> G["Deploy<br/>scp + ssh"]
  end
  F -.-> R[(Registry en EC2)]
  G --> S["Servidor EC2<br/>docker-compose up -d"]
  R -.pull.-> S
  subgraph CI["GitHub Actions (2026)"]
    V["scripts/verify.sh<br/>mvn package + docker compose build<br/>+ prueba de la imagen"]
  end
  A --> V
```

## Paso a paso

| Etapa | Archivo | Qué hace |
|---|---|---|
| Build | [`jenkins/build/mvn.sh`](jenkins/build/mvn.sh) | Corre Maven **dentro de un contenedor** `maven:3-alpine`, con `~/.m2` montado como volumen para no bajar las dependencias en cada build. |
| Imagen | [`jenkins/build/build.sh`](jenkins/build/build.sh), [`dockerfile-java`](jenkins/build/dockerfile-java), [`docker-compose-build.yml`](jenkins/build/docker-compose-build.yml) | Copia el `.jar` y arma la imagen `app:$BUILD_TAG` sobre una base que sólo trae el JRE. |
| Test | [`jenkins/test/test.sh`](jenkins/test/test.sh) | `mvn test` en el mismo contenedor: las 6 pruebas JUnit de [`CalculadoraTest`](java-app/src/test/java/junit/CalculadoraTest.java). |
| Push | [`jenkins/push/push.sh`](jenkins/push/push.sh) | Etiqueta la imagen con `$BUILD_TAG` y la sube al registry privado (`registry.example.com:5000`). |
| Deploy | [`jenkins/deploy/deploy.sh`](jenkins/deploy/deploy.sh), [`publish`](jenkins/deploy/publish) | Copia por `scp` un archivo con el nombre y el tag de la imagen y un script; por `ssh` lo ejecuta en el servidor, que levanta la versión nueva con `docker-compose up -d`. |

El orquestador es el [`jenkinsfile`](jenkinsfile) declarativo, con un stage por etapa:

```groovy
stage('Build')  { steps { sh './jenkins/build/mvn.sh mvn -B -DskipTests clean package'; sh './jenkins/build/build.sh' } }
stage('Test')   { steps { sh './jenkins/test/test.sh mvn test' } }
stage('Push')   { steps { sh './jenkins/push/push.sh' } }
stage('Deploy') { steps { sh './jenkins/deploy/deploy.sh' } }
```

Los hosts reales se reemplazaron por `registry.example.com` y `app-server.example.com`.

## Inicio rápido

Requisitos: Docker con el plugin `docker compose`, en Linux, macOS o WSL2 (en Git Bash de Windows la conversión de rutas rompe el montaje del volumen). Un solo comando después de clonar:

```bash
git clone https://github.com/reyalejandro/jenkins-docker-ec2-pipeline.git && cd jenkins-docker-ec2-pipeline && ./scripts/verify.sh
```

[`scripts/verify.sh`](scripts/verify.sh) es lo mismo que corre el CI:

1. `mvn -B package` dentro de `maven:3-alpine`: compila, corre las 6 pruebas JUnit y arma el `.jar`.
2. `docker compose build` con el `dockerfile-java` y el `docker-compose-build.yml` originales; queda la imagen `app:local`.
3. Arranca la imagen y comprueba que tiene el JRE (`java -version`) y la clase compilada dentro del `.jar`.
4. Como dato, corre el `CMD` original y muestra su salida (ver «Qué salió mal»).

**Qué no se puede correr sin AWS:** los stages Push y Deploy necesitan el registry en EC2, el servidor de destino y la clave SSH de la clase. No están en el CI.

## Integración continua y página

| Workflow | Cuándo corre | Qué hace |
|---|---|---|
| [`ci.yml`](.github/workflows/ci.yml) | push a `main`, pull request, manual | Corre `scripts/verify.sh` y guarda los reportes de JUnit (`surefire-reports`) como artefacto. |
| [`pages.yml`](.github/workflows/pages.yml) | push a `main` que toque `site/`, `java-app/`, `jenkins/build/`, `scripts/` o el propio workflow; manual | Corre la misma verificación, convierte los XML de Surefire en `report.json`, guarda el log y publica [`site/`](site/index.html) en GitHub Pages. La portada muestra ese reporte real. |

Las acciones están fijadas por SHA y los workflows tienen permisos mínimos (`contents: read`; `pages: write` e `id-token: write` sólo en el job de deploy).

## Herramientas y metodologías

### Herramientas

| Herramienta | Qué es | Qué hace en este proyecto | Para qué sirve |
|---|---|---|---|
| Jenkins | Servidor de automatización de CI/CD | Ejecuta el [`jenkinsfile`](jenkinsfile) con los stages Build, Test, Push y Deploy | Automatizar build, pruebas y despliegues en servidores propios |
| Jenkinsfile (pipeline declarativo) | El pipeline de Jenkins escrito como código Groovy | Define los 4 stages y qué script corre cada uno | Versionar el pipeline junto al código |
| Java 8 | Lenguaje y plataforma | La app de ejemplo: [`Calculadora.java`](java-app/src/main/java/junit/Calculadora.java) | Aplicaciones backend en la JVM |
| Maven | Herramienta de build y dependencias de Java | Compila, corre las pruebas y empaqueta el `.jar` según [`pom.xml`](java-app/pom.xml) | Builds Java repetibles con dependencias declaradas |
| Maven Surefire | Plugin de Maven que ejecuta las pruebas | Corre JUnit y escribe los reportes XML que lee la página | Reportes de pruebas que otras herramientas entienden |
| JUnit 4 (4.13.2) | Framework de pruebas unitarias | 6 pruebas de suma, resta, multiplicación, división y memoria (`ans`) con `@Before`/`@After` | Verificar el código en cada build |
| Docker | Motor de contenedores | Corre Maven en un contenedor y arma la imagen de la app | Mismo entorno en cualquier máquina |
| `maven:3-alpine` | Imagen oficial de Maven con JDK 8 | Entorno de build y prueba; el agente no instala Java | Builds sin depender de lo instalado en el agente |
| `openjdk:8-jre-alpine` / `eclipse-temurin:8-jre-alpine` | Imágenes base con sólo el JRE | Base de la imagen de la app; en 2026 la primera ya no existe y `verify.sh` usa la segunda con ese nombre | Imágenes de ejecución livianas, sin herramientas de build |
| Docker Compose | Herramienta para definir contenedores en YAML | Construye la imagen (`docker-compose-build.yml`) y la levanta en el servidor (`docker-compose up -d`) | Describir build y ejecución en un archivo |
| Docker Registry | Servidor que guarda imágenes | Registry privado en el puerto 5000 de una EC2 | Distribuir imágenes propias sin Docker Hub |
| AWS EC2 | Máquinas virtuales de Amazon | Una instancia con el registry y otra que corre la app | Servidores en la nube |
| SSH / SCP | Acceso remoto y copia de archivos cifrados | `deploy.sh` copia el tag y el script `publish` y los ejecuta en el servidor | Desplegar en servidores sin agente |
| Bash | Shell de Unix | Todos los scripts de stage y `verify.sh` | Unir herramientas de línea de comandos |
| Git y GitHub | Control de versiones y hosting de código | Historial desde 2021, CI y página | Colaborar y auditar cambios |
| GitHub Actions | CI/CD integrado en GitHub | `ci.yml` y `pages.yml` reproducen build, prueba e imagen en cada push | CI sin mantener un servidor de Jenkins |
| GitHub Pages | Hosting estático de GitHub | Publica `site/` con el reporte real del último deploy | Documentación y demos gratis |
| Python | Lenguaje de scripting | En `pages.yml` convierte los XML de Surefire en `report.json` | Transformar datos de CI |
| Mermaid | Diagramas escritos como texto | El diagrama de este README | Diagramas versionados con el código |
| HTML, CSS y JavaScript | Tecnologías web | La página: diagrama SVG animado con CSS y lectura de `report.json` | Una página sin frameworks ni dependencias |

### Metodologías y prácticas

| Metodología o práctica | Cómo se aplica en el repo |
|---|---|
| Integración y entrega continuas (CI/CD) | Cada build de Jenkins compila, prueba, publica la imagen y despliega; hoy GitHub Actions repite build, prueba e imagen en cada push. |
| Pipeline as Code | El pipeline vive en el [`jenkinsfile`](jenkinsfile) y en `.github/workflows/`, versionado con la app. |
| Builds en contenedores (entorno de build inmutable) | Maven corre en `maven:3-alpine`; el resultado no depende de lo que tenga instalado el agente. |
| Artefactos versionados e inmutables | La imagen se etiqueta con `$BUILD_TAG` y el servidor despliega exactamente ese tag. |
| Pruebas automatizadas como compuerta de calidad | El stage Test corre antes de Push y Deploy: si falla, Jenkins no publica. En el CI, `set -euo pipefail` corta en el primer error. |
| Imagen de ejecución mínima | La imagen final sólo lleva el JRE y el `.jar`, no Maven ni el JDK. |
| Docs as code | README con Mermaid y una página generada desde el repo, con el reporte real del CI. |
| Seguridad de la cadena de suministro (DevSecOps) | Acciones de GitHub fijadas por SHA y permisos mínimos por job. Los hosts reales se reemplazaron por `example.com`. |
| Postmortem sin culpables (formato breve) | La sección «Qué salió mal» describe qué falló, por qué y cómo se resolvió, sin reescribir el código de 2021. |
| Trabajo sobre una sola rama (estilo trunk-based) | Todos los commits van a `main`. En un equipo agregaría pull requests cortos con el CI como check obligatorio. |

No apliqué Scrum ni Kanban: fue un trabajo individual de bootcamp.

## Qué salió mal y cómo lo resolví

Problemas que aparecieron al reproducir el ejercicio en diciembre de 2026, todos vistos en los logs del CI:

1. **La imagen base desapareció.** `openjdk:8-jre-alpine` ya no existe en Docker Hub (`not found`) y el build de la imagen fallaba. Para no tocar el Dockerfile histórico, `verify.sh` baja `eclipse-temurin:8-jre-alpine`, su reemplazo directo, y le pone localmente el nombre viejo.
2. **Rutas fijas de mi máquina.** `mvn.sh` y `test.sh` montan `/home/alejandro/jenkins/pipeline/java-app`, así que sólo funcionaban en ese agente. `verify.sh` monta la carpeta del repo clonado.
3. **El contenedor no ejecuta nada.** El `CMD` es `java -jar /app/app.jar`, pero el `.jar` no tiene `Main-Class` y `Calculadora` no tiene `main`: el log muestra `no main manifest attribute`. Por eso el CI verifica la imagen de otra forma (JRE presente y la clase dentro del `.jar`) y deja esa salida como dato.
4. **`docker-compose` v1 ya no está en los runners.** Uso `docker compose` (v2), que lee el mismo archivo; avisa que el atributo `version` está obsoleto.
5. **Un error mío al escribir el script.** Una continuación de línea mal escapada hizo que Maven recibiera la fase `n` (`Unknown lifecycle phase "n"`). Lo vi en el CI y lo corregí en el commit siguiente.

## Qué mejoraría

Es un ejercicio de 2021 y lo dejo como estaba. Con lo que sé hoy:

1. **Credenciales:** la clave SSH vivía en un archivo del agente. Hoy va en el almacén de credenciales de Jenkins y se usa con `sshagent`.
2. **Permisos:** sacaría el `chmod -R 777` del stage Build.
3. **Registry:** con TLS y usuario, no un registry abierto en el puerto 5000.
4. **Imagen:** `eclipse-temurin` en el Dockerfile, usuario no root, `CMD` en formato JSON y un `HEALTHCHECK`; y una app con `main` (o un servicio HTTP) para que el contenedor haga algo.
5. **Tag inmutable:** el hash del commit en vez del número de build, y desplegar exactamente la imagen probada.
6. **Orden:** probar antes de construir la imagen, para no armar algo que no pasó las pruebas.
7. **Rutas:** usar `$WORKSPACE` de Jenkins en vez de rutas absolutas de mi usuario.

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
