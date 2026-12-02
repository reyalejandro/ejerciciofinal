# jenkins-docker-ec2-pipeline

[![CI](https://github.com/reyalejandro/jenkins-docker-ec2-pipeline/actions/workflows/ci.yml/badge.svg)](https://github.com/reyalejandro/jenkins-docker-ec2-pipeline/actions/workflows/ci.yml)
[![Pages](https://github.com/reyalejandro/jenkins-docker-ec2-pipeline/actions/workflows/pages.yml/badge.svg)](https://reyalejandro.github.io/jenkins-docker-ec2-pipeline/)

> **English summary.** Final project of Tsoft's internal DevOps course. A declarative Jenkins pipeline with four stages. **Build** packages a Java app with Maven inside a container (tests skipped) and builds its Docker image; **Test** then runs the JUnit tests in the same container; **Push** sends the image to a private registry on an AWS EC2 host; **Deploy** copies a script to that same host over SSH, which pulls the image from its own registry (`localhost:5000`) and starts it with docker-compose. The original code is kept as it was. I later added a GitHub Actions workflow and one script (`scripts/verify.sh`) that reproduce the parts that do not need AWS: Maven tests and packaging in a container (a maintained Maven image with JDK 17, compiling for Java 8: `maven:3-alpine` is deprecated, and its current JDK 8 Alpine counterpart failed the TLS handshake with Maven Central), and the Docker image built from the original Dockerfile and compose file. The page shows the test report and log of the same CI run behind the badge. Live page with the latest real test report: **https://reyalejandro.github.io/jenkins-docker-ec2-pipeline/**

Ejercicio final del curso interno de DevOps de Tsoft. El repositorio se llamaba `ejerciciofinal`.

## Qué resuelve

Llevar un cambio de código a un servidor sin pasos manuales: cada build de Jenkins compila la app Java, arma una imagen Docker etiquetada con `$BUILD_TAG` (la variable de Jenkins con la forma `jenkins-<job>-<número de build>`), corre las pruebas, sube la imagen a un registry privado en una instancia EC2 y la levanta en esa misma instancia. El agente de Jenkins no necesita Java ni Maven instalados, porque el build corre dentro de un contenedor.

## Flujo

```mermaid
flowchart LR
  A[Git push] --> B[Jenkins]
  subgraph Pipeline["jenkinsfile (original)"]
    subgraph BuildStage["stage Build"]
      C["mvn -DskipTests package<br/>en maven:3-alpine"]
      C --> D["docker-compose build<br/>imagen app:$BUILD_TAG"]
    end
    B --> C
    D --> E["stage Test<br/>mvn test"]
    E --> F["stage Push<br/>docker push :5000"]
    F --> G["stage Deploy<br/>scp + ssh"]
  end
  subgraph EC2["Una instancia EC2 (ec2-host.example.com)"]
    R[(Registry :5000)]
    S["publish<br/>docker-compose up -d"]
    R -.pull localhost:5000.-> S
  end
  F --> R
  G --> S
  subgraph CI["GitHub Actions"]
    V["scripts/verify.sh<br/>mvn package + docker compose build<br/>+ prueba de la imagen"]
  end
  A --> V
```

## Paso a paso

Para reconstruir el proyecto de 0 a 100 (requisitos, orden de los archivos, comandos y salidas esperadas), ver [`docs/paso-a-paso.md`](docs/paso-a-paso.md).

| Etapa | Archivo | Qué hace |
|---|---|---|
| Build (1/2) | [`jenkins/build/mvn.sh`](jenkins/build/mvn.sh) | Corre `mvn -B -DskipTests clean package` **dentro de un contenedor** `maven:3-alpine`, con `~/.m2` montado como volumen para no bajar las dependencias en cada build. |
| Build (2/2): imagen | [`jenkins/build/build.sh`](jenkins/build/build.sh), [`dockerfile-java`](jenkins/build/dockerfile-java), [`docker-compose-build.yml`](jenkins/build/docker-compose-build.yml) | Copia el `.jar` y arma la imagen `app:$BUILD_TAG` sobre una base que sólo trae el JRE. |
| Test | [`jenkins/test/test.sh`](jenkins/test/test.sh) | `mvn test` en el mismo contenedor: las 6 pruebas JUnit de [`CalculadoraTest`](java-app/src/test/java/junit/CalculadoraTest.java). |
| Push | [`jenkins/push/push.sh`](jenkins/push/push.sh) | Etiqueta la imagen como `ec2-host.example.com:5000/app:$BUILD_TAG` y la sube al registry privado de la instancia EC2. |
| Deploy | [`jenkins/deploy/deploy.sh`](jenkins/deploy/deploy.sh), [`publish`](jenkins/deploy/publish) | Escribe en `/tmp/.auth` el nombre (`app`) y el tag de la imagen, lo copia por `scp` junto con el script `publish` a la **misma** instancia y por `ssh` ejecuta `publish`, que lee esas dos líneas con `sed`, exporta `REGISTRY=localhost:5000`, `IMAGE` y `TAG`, y corre `docker-compose up -d` en `~/jenkins/`. |

El orquestador es el [`jenkinsfile`](jenkinsfile) declarativo, con **4 stages** (Build, Test, Push y Deploy); la imagen se arma dentro del stage Build. Así es el stage Build tal como está en el archivo:

```groovy
stage('Build') {
    steps {
        sh '''
                chmod -R 777 *
                ./jenkins/build/mvn.sh mvn -B -DskipTests clean package
                ./jenkins/build/build.sh 

            '''
    }
}
```

Los otros tres stages llaman a un solo script cada uno: `./jenkins/test/test.sh mvn test`, `./jenkins/push/push.sh` y `./jenkins/deploy/deploy.sh`.

**Un solo servidor.** El registry y la app corrían en la misma instancia EC2: `publish` baja la imagen de `localhost:5000`, y en el código original el host de `push.sh` y el de `deploy.sh` eran el mismo. Al anonimizar el repo se le habían puesto dos nombres distintos; hoy ambos scripts usan el mismo marcador, `ec2-host.example.com`.

**Lo que no está en el repo.** El `docker-compose.yml` que `publish` levanta en `~/jenkins/` del servidor (el que debía leer `REGISTRY`, `IMAGE` y `TAG`) no está en el repo, y tampoco la configuración del registry ni de la instancia. Por eso desde el repo no se puede comprobar qué imagen terminaba corriendo: lo único verificable es que el tag llega al servidor como variable de entorno.

## Inicio rápido

Requisitos: Docker con el plugin `docker compose`, en Linux, macOS o WSL2 (en Git Bash de Windows la conversión de rutas rompe el montaje del volumen). Un solo comando después de clonar:

```bash
git clone https://github.com/reyalejandro/jenkins-docker-ec2-pipeline.git && cd jenkins-docker-ec2-pipeline && ./scripts/verify.sh
```

[`scripts/verify.sh`](scripts/verify.sh) es lo mismo que corre el CI:

1. `mvn -B package` dentro de `maven:3.9.16-eclipse-temurin-17-alpine` (imagen mantenida en lugar de la deprecada `maven:3-alpine`, fijada por digest; el `pom.xml` sigue compilando para Java 8) y con tu usuario, así `java-app/target` no queda de root: compila, corre las 6 pruebas JUnit y arma el `.jar`. Las dependencias quedan en tu `~/.m2/repository`, como en el `mvn.sh` original, y Maven reintenta las descargas que fallan. A diferencia del `jenkinsfile`, acá las pruebas corren antes de armar la imagen.
2. `docker compose build` con el `dockerfile-java` y el `docker-compose-build.yml` originales; queda la imagen `app:local`. Un build context con nombre (`additional_contexts`, pasado por stdin) reemplaza `openjdk:8-jre-alpine` por `eclipse-temurin:8-jre-alpine` fijada por digest sólo en ese build, sin retaguear imágenes en tu Docker.
3. Arranca la imagen y comprueba que tiene el JRE (`java -version`) y la clase compilada dentro del `.jar`.
4. Como dato, corre el `CMD` original y muestra su salida (ver «Qué salió mal»).

**Qué no se puede correr sin AWS:** los stages Push y Deploy necesitan la instancia EC2 con su registry, el `docker-compose.yml` del servidor y la clave SSH de la clase. No están en el CI.

## Integración continua y página

| Workflow | Cuándo corre | Qué hace |
|---|---|---|
| [`ci.yml`](.github/workflows/ci.yml) | push a `main` y pull request que no toquen sólo `site/` o `*.md`; manual | Corre `scripts/verify.sh` guardando su log (sin la fecha de la corrida), falla si lo que publica la página tiene fechas, convierte los XML de Surefire en `report.json` y sube dos artefactos: `evidence` (`report.json` y el log) y `surefire-reports`. |
| [`pages.yml`](.github/workflows/pages.yml) | al terminar bien `ci.yml` en `main` (por push o manual); push a `main` que toque `site/` o el propio workflow; manual | No vuelve a correr nada: baja con `gh run download` el artefacto `evidence` de esa corrida de CI (o de la última exitosa en `main`) y publica [`site/`](site/index.html) en GitHub Pages. La portada muestra ese reporte y ese log. Si el artefacto ya venció (GitHub los borra a los 90 días) y la publicación vino de un cambio en `site/` o de una corrida manual, reusa el `report.json` y el log ya publicados. |

Las acciones están fijadas por SHA y los workflows tienen permisos mínimos (`contents: read`; `actions: read` sólo en el job que baja el artefacto; `persist-credentials: false` en los checkouts; `pages: write` e `id-token: write` sólo en el job de deploy). Los runners están fijados en `ubuntu-24.04`.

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
| `maven:3-alpine` / `maven:3.9.16-eclipse-temurin-17-alpine` | Imágenes oficiales de Maven (JDK 8 / JDK 17) | Entorno de build y prueba; el agente no instala Java. La primera, la del código original, está deprecada y su par actual con JDK 8 falló el handshake TLS con Maven Central; `verify.sh` usa la segunda, fijada por digest, y compila para Java 8 | Builds sin depender de lo instalado en el agente |
| `openjdk:8-jre-alpine` / `eclipse-temurin:8-jre-alpine` | Imágenes base con sólo el JRE | Base de la imagen de la app; hoy la primera ya no existe y `verify.sh` usa la segunda en su lugar con un build context con nombre | Imágenes de ejecución livianas, sin herramientas de build |
| Docker Compose | Herramienta para definir contenedores en YAML | Construye la imagen (`docker-compose-build.yml`) y la levanta en el servidor (`docker-compose up -d`) | Describir build y ejecución en un archivo |
| Docker Hub | Registro público de imágenes de Docker | De ahí salen las imágenes de Maven y `eclipse-temurin:8-jre-alpine` (y de ahí salía `openjdk:8-jre-alpine` en el código original) | Bajar imágenes base oficiales |
| Docker Registry | Servidor que guarda imágenes | Registry privado en el puerto 5000 de la instancia EC2; `push.sh` sube la imagen y `publish` la baja desde `localhost:5000` | Distribuir imágenes propias sin Docker Hub |
| AWS EC2 | Máquinas virtuales de Amazon | Una sola instancia que corría el registry y la app | Servidores en la nube |
| SSH / SCP | Acceso remoto y copia de archivos cifrados | `deploy.sh` copia `/tmp/.auth` y el script `publish` y lo ejecuta en el servidor | Desplegar en servidores sin agente |
| Bash | Shell de Unix | Todos los scripts de stage y `verify.sh` | Unir herramientas de línea de comandos |
| `sed` | Editor de texto por línea de comandos | En `publish`, `sed -n '1p'` y `sed -n '2p'` leen el nombre y el tag de la imagen de `/tmp/.auth` | Extraer o transformar texto en scripts |
| `grep` | Buscador de patrones en texto | En `verify.sh` comprueba que `junit/Calculadora.class` esté dentro del `.jar` | Validar salidas de comandos |
| `unzip` | Herramienta para listar y extraer archivos ZIP | En `verify.sh`, `unzip -l` lista el contenido del `.jar` (un ZIP) dentro de la imagen | Inspeccionar artefactos Java |
| `tee` | Copia la entrada a la salida y a un archivo | En `ci.yml` guarda el log de `verify.sh` en `site/verify-log.txt` sin ocultarlo del log del CI | Guardar logs y verlos a la vez |
| `cp`, `chmod`, `mkdir` | Utilidades básicas de Unix | `build.sh` y `verify.sh` copian el `.jar`; el stage Build hace `chmod -R 777 *`; el Dockerfile crea `/app` | Preparar archivos para el build |
| Git y GitHub | Control de versiones y hosting de código | Historial desde el código original, CI y página | Colaborar y auditar cambios |
| GitHub Actions | CI/CD integrado en GitHub | `ci.yml` reproduce build, prueba e imagen en cada push con cambios de código; `pages.yml` publica su evidencia | CI sin mantener un servidor de Jenkins |
| `actions/checkout` | Acción oficial de GitHub | Baja el repo en el runner, en los dos workflows | Que el job tenga el código |
| `actions/upload-artifact` | Acción oficial de GitHub | En `ci.yml` guarda los reportes de JUnit (`surefire-reports`) y la evidencia de la página (`evidence`) | Descargar reportes de una corrida |
| `actions/upload-pages-artifact` | Acción oficial de GitHub | Empaqueta la carpeta `site/` con `report.json` y el log bajados de la corrida de CI | Entregar el sitio al deploy |
| `actions/deploy-pages` | Acción oficial de GitHub | Publica ese paquete en el entorno `github-pages` | Desplegar el sitio |
| GitHub Pages | Hosting estático de GitHub | Publica `site/` con el reporte real de la última corrida de CI exitosa | Documentación y demos gratis |
| Python | Lenguaje de scripting | En `ci.yml` convierte los XML de Surefire en `report.json` (con `xml.etree` y `json` de la biblioteca estándar) | Transformar datos de CI |
| Mermaid | Diagramas escritos como texto | El diagrama de este README | Diagramas versionados con el código |
| HTML, CSS y JavaScript | Tecnologías web | La página: diagrama SVG animado con CSS y lectura de `report.json` con DOM y `textContent` | Una página sin frameworks ni dependencias |

### Metodologías y prácticas

| Metodología o práctica | Cómo se aplica en el repo |
|---|---|
| Integración y entrega continuas (CI/CD) | Cada build de Jenkins compila, prueba, publica la imagen y despliega; hoy GitHub Actions repite build, prueba e imagen en cada push. |
| Pipeline as Code | El pipeline vive en el [`jenkinsfile`](jenkinsfile) y en `.github/workflows/`, versionado con la app. |
| Builds en contenedores (entorno de build inmutable) | Maven corre en una imagen fija (`maven:3-alpine` en el código original; hoy su reemplazo fijado por digest); el resultado no depende de lo que tenga instalado el agente. |
| Artefactos versionados (a medias) | Cada build etiqueta su imagen con `$BUILD_TAG` (`jenkins-<job>-<número>`), así que cada corrida produce un tag distinto, y `deploy.sh` le pasa ese tag al servidor. No es un artefacto inmutable: el tag no identifica el commit, y como el `docker-compose.yml` del servidor no está en el repo no se puede comprobar que se desplegara ese tag (ver «Qué mejoraría», punto 5). |
| Pruebas automatizadas como compuerta de calidad | El stage Test corre antes de Push y Deploy: si falla, Jenkins no publica. En el CI, `set -euo pipefail` corta en el primer error. |
| Imagen de ejecución mínima | La imagen final sólo lleva el JRE y el `.jar`, no Maven ni el JDK. |
| Docs as code | README con Mermaid y una página generada desde el repo, con el reporte y el log de la misma corrida de CI que muestra el badge. |
| Seguridad de la cadena de suministro (DevSecOps) | Acciones de GitHub fijadas por SHA, imágenes de `verify.sh` fijadas por digest, permisos mínimos por job y Maven sin root. Los hosts reales se reemplazaron por `example.com`. |
| Postmortem sin culpables (formato breve) | La sección «Qué salió mal» describe qué falló, por qué y cómo se resolvió, sin reescribir el código original. |
| Trabajo sobre una sola rama (estilo trunk-based) | Todos los commits van a `main`. En un equipo agregaría pull requests cortos con el CI como check obligatorio. |

No apliqué Scrum ni Kanban: fue un trabajo individual del curso.

## Qué salió mal y cómo lo resolví

Problemas que aparecieron al reproducir y documentar el ejercicio (del 1 al 5, el 7 y el 8, vistos en los logs del CI; el 6, en una revisión de la documentación). La tabla de commits de [`docs/paso-a-paso.md`](docs/paso-a-paso.md#paso-8-reproducir-build-y-test-sin-aws-scriptsverifysh) muestra qué commit arregló los puntos 1, 5, 7 y 8:

1. **La imagen base desapareció.** `openjdk:8-jre-alpine` ya no existe en Docker Hub (`not found`) y el build de la imagen fallaba. Para no tocar el Dockerfile histórico, `verify.sh` usaba `eclipse-temurin:8-jre-alpine`, su reemplazo directo, retagueada localmente con el nombre viejo; eso pisaba esa etiqueta en el Docker de quien lo corría, así que hoy el reemplazo se hace sólo dentro del build, con un build context con nombre.
2. **Rutas fijas de mi máquina.** `mvn.sh` y `test.sh` montan `/home/alejandro/jenkins/pipeline/java-app`, así que sólo funcionaban en ese agente. `verify.sh` monta la carpeta del repo clonado.
3. **El contenedor no ejecuta nada.** El `CMD` es `java -jar /app/app.jar`, pero el `.jar` no tiene `Main-Class` y `Calculadora` no tiene `main`: el log muestra `no main manifest attribute`. Por eso el CI verifica la imagen de otra forma (JRE presente y la clase dentro del `.jar`) y deja esa salida como dato.
4. **`docker-compose` v1 ya no está en los runners.** Uso `docker compose` (v2), que lee el mismo archivo; avisa que el atributo `version` está obsoleto.
5. **Un error mío al escribir el script.** Una continuación de línea mal escapada hizo que Maven recibiera la fase `n` (`Unknown lifecycle phase "n"`). Lo vi en el CI y lo corregí en el commit siguiente.
6. **Un servidor con dos nombres.** Al reemplazar los hosts reales por `example.com` le puse un nombre al registry y otro al servidor de la app, y la documentación terminó describiendo dos instancias. Comparando con el código original (sin publicar los hosts) vi que eran la misma, lo que coincide con `publish` bajando la imagen de `localhost:5000`. Unifiqué el marcador en `push.sh` y `deploy.sh` (sólo el nombre del host, sin tocar la lógica) y corregí README y página.
7. **Maven corría como root.** El contenedor de Maven dejaba `java-app/target` con archivos de root en la carpeta montada. `verify.sh` corre Maven con tu usuario (`--user`) y falla si `target` queda de otro usuario.
8. **JDK 8 sin handshake TLS.** La imagen de Maven con JDK 8 en Alpine, el par actual de `maven:3-alpine`, falló el handshake TLS con Maven Central. Pasé a `maven:3.9.16-eclipse-temurin-17-alpine`, fijada por digest; el `pom.xml` sigue compilando para Java 8.

## Qué mejoraría

Es un ejercicio del curso y lo dejo como estaba. Con lo que sé hoy:

1. **Credenciales:** la clave SSH vivía en un archivo del agente. Hoy va en el almacén de credenciales de Jenkins y se usa con `sshagent`.
2. **Permisos:** sacaría el `chmod -R 777` del stage Build.
3. **Registry:** con TLS y usuario, no un registry abierto en el puerto 5000.
4. **Imagen:** `eclipse-temurin` en el Dockerfile, usuario no root, `CMD` en formato JSON y un `HEALTHCHECK`; y una app con `main` (o un servicio HTTP) para que el contenedor haga algo.
5. **Tag inmutable:** el hash del commit en vez de `$BUILD_TAG`, desplegar exactamente la imagen probada y versionar en el repo el `docker-compose.yml` del servidor.
6. **Orden:** probar antes de construir la imagen, para no armar algo que no pasó las pruebas.
7. **Rutas:** usar `$WORKSPACE` de Jenkins en vez de rutas absolutas de mi usuario.

Propuesta, no ejecutada en este repo:

```groovy
stage('Deploy') {
  steps {
    sshagent(credentials: ['deploy-ec2']) {
      sh 'ssh ubuntu@ec2-host.example.com "IMAGE=app TAG=${GIT_COMMIT} docker compose up -d"'
    }
  }
}
```
