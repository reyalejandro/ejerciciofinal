# Paso a paso: cómo se arma este proyecto de 0 a 100

Guía para quien quiera reconstruir el proyecto sin contexto. Tiene dos partes:

- **Parte A, lo original (diciembre de 2021, bootcamp DevOps de Tsoft):** la app Java, los scripts de `jenkins/` y el `jenkinsfile`. Ese código quedó como estaba.
- **Parte B, lo agregado más tarde:** `scripts/verify.sh`, los dos workflows de GitHub Actions, la página en `site/` y la documentación. Reproducen sin AWS lo que se puede reproducir.

Cada paso sale de los archivos y de `git log`. Donde el repo no guarda algo (la configuración del agente de Jenkins, la instancia EC2, el `docker-compose.yml` del servidor), lo digo en vez de suponerlo.

## 0. Requisitos

| Qué | Para qué | Parte |
|---|---|---|
| Un agente Linux con Jenkins, Docker y `docker-compose` (v1) | Correr el `jenkinsfile`; Maven corre dentro de un contenedor, así que el agente **no** necesita Java ni Maven | A |
| Git y un repo en GitHub | Que Jenkins baje el código | A |
| Una instancia AWS EC2 con Docker, `docker-compose`, un registry en el puerto 5000 y un `~/jenkins/docker-compose.yml` | Recibir la imagen (Push) y levantarla (Deploy). Nada de esto está en el repo | A |
| Una clave SSH para esa instancia en el agente (`/tmp/tf_pipeline/class_key.pem`) y una copia de `publish` en `/tmp/jenkins/deploy/publish` | `deploy.sh` usa esas dos rutas fijas del agente, fuera del workspace | A |
| Docker con el plugin `docker compose` (v2), en Linux, macOS o WSL2 | Correr `scripts/verify.sh`. En Git Bash de Windows la conversión de rutas rompe el montaje del volumen | B |
| Una cuenta de GitHub con Actions y Pages, y opcionalmente la CLI `gh` | CI, página y seguir las corridas desde la terminal | B |

## Parte A: lo original (2021)

El historial de 2021 no registra el orden archivo por archivo: el primer commit (`d5ffd2e`) subió casi todo junto, `push.sh` llegó en un commit aparte (`f972e2a`, «Add files via upload») y el resto son correcciones. El orden de abajo es el de las dependencias: cada paso usa lo que armó el anterior.

### Paso 1. La app Java y sus pruebas

Archivos: [`java-app/pom.xml`](../java-app/pom.xml), [`Calculadora.java`](../java-app/src/main/java/junit/Calculadora.java) y [`CalculadoraTest.java`](../java-app/src/test/java/junit/CalculadoraTest.java).

- Por qué primero: todo lo demás compila, prueba o empaqueta esta app.
- El `pom.xml` declara `packaging` `jar`, Java 8 (`maven.compiler.source` y `target` en `1.8`) y JUnit 4.13.2 con `scope` `test`.
- `Calculadora` suma, resta, multiplica, divide y guarda el último resultado en `ans`. No tiene `main` (eso trae un problema en el paso 3).
- `CalculadoraTest` tiene 6 pruebas (`testSum`, `testAnsSum`, `testSub`, `testSumAgain`, `testDiv`, `testMulti`), con `@Before` creando una calculadora nueva para cada una.

Cómo se prueba hoy, sin instalar Maven (la imagen de 2021, `maven:3-alpine`, está deprecada; uso la de `verify.sh`):

```bash
docker run --rm --user "$(id -u):$(id -g)" -e MAVEN_CONFIG=/tmp/.m2 -v "$PWD/java-app":/app -w /app \
  maven:3.9.16-eclipse-temurin-17-alpine mvn -B -Duser.home=/tmp package
```

Salida esperada:

```text
[INFO] Tests run: 6, Failures: 0, Errors: 0, Skipped: 0
[INFO] Building jar: /app/target/bootcamp-2021-5-1.0-SNAPSHOT.jar
[INFO] BUILD SUCCESS
```

### Paso 2. Maven dentro de un contenedor: `mvn.sh`

Archivo: [`jenkins/build/mvn.sh`](../jenkins/build/mvn.sh).

- Qué hace: `docker run --rm -v /root/.m2:/root/.m2 -v $PROJ/java-app:/app -w /app maven:3-alpine "$@"`. Recibe el comando de Maven como argumentos (`"$@"`), así el mismo script sirve para cualquier fase.
- Por qué: el agente no instala Java ni Maven, y el volumen `/root/.m2` guarda las dependencias entre builds para no bajarlas cada vez.
- Uso en el pipeline: `./jenkins/build/mvn.sh mvn -B -DskipTests clean package`. Imprime `* Building jar!*` y deja el `.jar` en `java-app/target/`.
- Lo que muestra el historial: la primera versión montaba `$PWD/java-app`; en `baa9571` y `5ee6184` pasó a una ruta absoluta del host, `/home/alejandro/jenkins/pipeline`, guardada en `PROJ`. El historial no dice por qué. Una causa habitual es que el Docker que recibe el `-v` resuelve la ruta en el host y no dentro del agente; el repo no guarda la configuración del agente para confirmarlo. Consecuencia: el script sólo funciona en esa máquina (ver «Errores», punto 2).

### Paso 3. La imagen de la app: `dockerfile-java`, `docker-compose-build.yml` y `build.sh`

Archivos: [`dockerfile-java`](../jenkins/build/dockerfile-java), [`docker-compose-build.yml`](../jenkins/build/docker-compose-build.yml) y [`build.sh`](../jenkins/build/build.sh), los tres en `jenkins/build/`.

- `dockerfile-java`: parte de `openjdk:8-jre-alpine` (sólo el JRE, sin Maven ni JDK), crea `/app`, copia el `.jar` como `/app/app.jar` y deja `CMD java -jar /app/app.jar`.
- `docker-compose-build.yml`: un servicio `app` con `image: "app:$BUILD_TAG"` que construye con ese Dockerfile. `$BUILD_TAG` es la variable de Jenkins con la forma `jenkins-<job>-<número de build>`, así cada build deja un tag distinto.
- `build.sh`: copia `java-app/target/*.jar` a `jenkins/build/` (el contexto del build) e imprime `*** Building image ***` antes de correr `docker-compose -f docker-compose-build.yml build --no-cache`.
- Por qué en este orden: la imagen necesita el `.jar` del paso 2.
- Salida esperada: la imagen `app:jenkins-<job>-<n>` en el Docker del agente.

### Paso 4. Las pruebas: `test.sh`

Archivo: [`jenkins/test/test.sh`](../jenkins/test/test.sh).

- Qué hace: lo mismo que `mvn.sh` (mismo contenedor y mismos volúmenes) con otro mensaje, `*** Testing ***`. En el pipeline se llama como `./jenkins/test/test.sh mvn test`.
- Salida esperada: `Tests run: 6, Failures: 0, Errors: 0, Skipped: 0`. Si una prueba falla, el stage falla y Jenkins no sigue con Push ni Deploy.
- Lo que muestra el historial: también empezó con `$PWD/java-app`; en `05417dd` pasó a una ruta dentro de `jenkins_home/workspace/...` y en `d58d076` a la misma ruta absoluta que `mvn.sh`.

### Paso 5. Subir la imagen al registry: `push.sh`

Archivo: [`jenkins/push/push.sh`](../jenkins/push/push.sh).

- Qué hace: `docker tag app:$BUILD_TAG ec2-host.example.com:5000/app:$BUILD_TAG` y `docker push` de ese nombre.
- Requiere el registry corriendo en el puerto 5000 de la instancia EC2. Cómo se levantó ese registry no está en el repo. Si un registry no tiene TLS, el Docker que hace el push tiene que tenerlo en `insecure-registries`; esa configuración tampoco está en el repo.
- `ec2-host.example.com` es un marcador: el host real se reemplazó al publicar el repo.

### Paso 6. Desplegar: `deploy.sh` y `publish`

Archivos: [`jenkins/deploy/deploy.sh`](../jenkins/deploy/deploy.sh) y [`jenkins/deploy/publish`](../jenkins/deploy/publish).

- `deploy.sh`, en el agente: escribe en `/tmp/.auth` dos líneas (`app` y `$BUILD_TAG`), copia por `scp` ese archivo y `/tmp/jenkins/deploy/publish` a `/tmp/` de la instancia y por `ssh` ejecuta `/tmp/publish`. Usa la clave `/tmp/tf_pipeline/class_key.pem` y el usuario `ubuntu`.
- `publish`, en la instancia: exporta `REGISTRY=localhost:5000`, `IMAGE` (línea 1 de `/tmp/.auth`, con `sed -n '1p'`) y `TAG` (línea 2), y corre `docker-compose up -d` en `~/jenkins/`.
- Por qué `localhost:5000`: el registry y la app estaban en la misma instancia.
- Lo que falta: el `~/jenkins/docker-compose.yml` del servidor, que debía usar `REGISTRY`, `IMAGE` y `TAG`, no está en el repo. Por eso no se puede comprobar qué imagen terminaba corriendo; lo verificable es que el tag llega al servidor como variable de entorno.

### Paso 7. El orquestador: `jenkinsfile`

Archivo: [`jenkinsfile`](../jenkinsfile), un pipeline declarativo con `agent any` y 4 stages:

| Stage | Comando |
|---|---|
| Build | `chmod -R 777 *`, después `./jenkins/build/mvn.sh mvn -B -DskipTests clean package` y `./jenkins/build/build.sh` |
| Test | `./jenkins/test/test.sh mvn test` |
| Push | `./jenkins/push/push.sh` |
| Deploy | `./jenkins/deploy/deploy.sh` |

- Por qué el `chmod`: los scripts están en Git con modo `100644`, sin permiso de ejecución (`git ls-files -s` lo muestra), así que el agente no podía correrlos con `./`. El primer intento (`b2819f4`) fue `chmod -R 777 /jenkins/build/mvn.sh`, con una barra inicial que apunta a la raíz del agente y no al workspace; en `e2d5ad9` quedó `chmod -R 777 *`. Funciona, pero da permisos de más: hoy usaría `git update-index --chmod=+x` sobre los scripts.
- El orden real: la imagen se arma en Build, **antes** de correr las pruebas en Test.
- El job de Jenkins (tipo Pipeline, con el script tomado del repo) no está versionado. Como el archivo se llama `jenkinsfile` en minúscula y Jenkins busca `Jenkinsfile` por defecto, el campo «Script Path» del job tiene que decir `jenkinsfile`.
- Salida esperada en Jenkins: los 4 stages en verde y la imagen `app:jenkins-<job>-<n>` corriendo en la instancia.

## Parte B: lo agregado más tarde

### Paso 8. Reproducir Build y Test sin AWS: `scripts/verify.sh`

Archivo: [`scripts/verify.sh`](../scripts/verify.sh), el único script nuevo y el único con permiso de ejecución en Git (`100755`).

La primera versión (`8381429`) hacía cuatro cosas: `mvn -B package` en `maven:3-alpine` montando la carpeta del repo clonado, copiar el `.jar`, `docker compose build` con el compose original y comprobar la imagen. Los cambios siguientes salieron de errores vistos en el CI:

| Commit | Cambio | Error que lo motivó |
|---|---|---|
| `ba53954` | Reemplazar la base `openjdk:8-jre-alpine` (retagueando `eclipse-temurin:8-jre-alpine`) y silenciar el log de descargas de Maven | La base ya no existe en Docker Hub (punto 1) |
| `ac6e47a` | Arreglar la continuación de línea del comando de Maven | `Unknown lifecycle phase "n"` (punto 5) |
| `2b6feeb` | Fallar si `java-app/target` queda de otro usuario | Maven corría como root y dejaba archivos de root en la carpeta montada (punto 7) |
| `74ef3ab` | Maven con `--user` y como imagen mantenida fijada por digest; la base JRE por un build context con nombre (`additional_contexts`) en vez de retaguear | El retag pisaba esa etiqueta en el Docker de quien corría el script (punto 1) |
| `fde0333` | Maven con JDK 17 compilando para Java 8 | La imagen de Maven con JDK 8 en Alpine falló el handshake TLS con Maven Central (punto 8) |

Cómo se corre, desde la raíz del repo:

```bash
./scripts/verify.sh
```

Salida esperada (líneas clave del log real del CI):

```text
== 1/3 Maven en contenedor (maven:3.9.16-eclipse-temurin-17-alpine, como tu usuario): compila, corre JUnit y arma el .jar
[INFO] Tests run: 6, Failures: 0, Errors: 0, Skipped: 0
[INFO] BUILD SUCCESS
== 2/3 Imagen Docker con el dockerfile y el compose originales
 app  Built
== 3/3 La imagen arranca: JRE presente y la clase compilada dentro del .jar
openjdk version "1.8.0_..."
... junit/Calculadora.class
== Informativo: el CMD original (java -jar) no tiene clase Main que ejecutar
no main manifest attribute, in /app/app.jar
OK: tests en verde, imagen app:local construida y verificada
```

`docker compose` también avisa que el atributo `version` del compose está obsoleto; es un aviso, no un error (punto 4). La línea `no main manifest attribute` es esperada (punto 3). A diferencia del `jenkinsfile`, acá las pruebas corren antes de armar la imagen.

### Paso 9. El CI: `.github/workflows/ci.yml`

Archivo: [`.github/workflows/ci.yml`](../.github/workflows/ci.yml).

- Primera versión (`8381429`): en cada push a `main`, pull request o a mano, baja el repo, corre `./scripts/verify.sh` y sube los XML de Surefire como artefacto `surefire-reports`. Las acciones fijadas por SHA y `permissions: contents: read` desde el principio.
- Después (`74ef3ab`): guarda el log con `tee` en `site/verify-log.txt`, un paso en Python convierte los XML de Surefire en `site/report.json` y los sube como artefacto `evidence`; se agregaron `paths-ignore` (`site/**` y `**.md` no disparan el CI), `concurrency` y el runner fijo `ubuntu-24.04`.
- Más tarde: el log pasa por `sed` antes del `tee` para borrar la línea `Finished at` de Maven y el `time="..."` de `docker compose`, `report.json` ya no lleva hora de generación, un paso falla si alguno de los dos tiene una fecha, y el checkout usa `persist-credentials: false` para que el token no quede en `.git/config` mientras corre Maven.
- Cómo se prueba: hacer push y mirar la pestaña Actions o el badge del README; desde la terminal, `gh run list -w ci.yml` y `gh run watch <id> --exit-status`.

### Paso 10. La página: `site/index.html` y `.github/workflows/pages.yml`

Archivos: [`site/index.html`](../site/index.html) y [`.github/workflows/pages.yml`](../.github/workflows/pages.yml), agregados en `dfbbe02` y ajustados después.

- La primera versión de `pages.yml` corría `verify.sh` por su cuenta y armaba ella misma el `report.json`. En `74ef3ab` ese trabajo pasó al CI, para que la página muestre la misma corrida que el badge.
- Hoy `pages.yml` no vuelve a correr nada: cuando termina bien un CI en `main` (por push o manual), baja con `gh run download` el artefacto `evidence` de esa corrida (o de la última exitosa, si se disparó a mano o por un cambio en `site/`), lo pone en `site/` y lo publica con `upload-pages-artifact` y `deploy-pages`. Si ese artefacto ya venció (GitHub los borra a los 90 días), relanza `ci.yml` con `gh workflow run` y no publica; al terminar, ese CI vuelve a disparar la publicación.
- Permisos: `actions: write` sólo en el job que baja el artefacto (y lo necesita para relanzar `ci.yml`); `pages: write` e `id-token: write` sólo en el job de deploy.
- Configuración del repo: en Settings → Pages, «Source» tiene que ser «GitHub Actions» para que `deploy-pages` pueda publicar.
- `index.html` es HTML, CSS y JavaScript sin dependencias: un diagrama SVG de los 4 stages, el reporte leído de `report.json` y el log de `verify-log.txt`, insertados con `textContent`. La página no muestra fechas ni horas de la corrida.
- Cómo se prueba: abrir https://reyalejandro.github.io/jenkins-docker-ec2-pipeline/ (o `curl -sI` y esperar `200`) y ver las 6 pruebas en verde.

### Paso 11. La documentación

[`README.md`](../README.md) con diagrama Mermaid, tablas de herramientas y metodologías, «Qué salió mal» y «Qué mejoraría», y esta guía. En `fea2c6a` se corrigió la descripción de los hosts (punto 6).

## Errores que aparecieron en el camino

Tomados de «Qué salió mal» del README, con el paso donde aparecen:

1. **La imagen base desapareció** (pasos 3 y 8). `openjdk:8-jre-alpine` da `not found` en Docker Hub. `verify.sh` la reemplaza por `eclipse-temurin:8-jre-alpine` sólo dentro del build, sin tocar el Dockerfile histórico.
2. **Rutas fijas de una máquina** (pasos 2 y 4). `mvn.sh` y `test.sh` montan `/home/alejandro/jenkins/pipeline/java-app`. `verify.sh` monta la carpeta del repo clonado.
3. **El contenedor no ejecuta nada** (paso 3). El `.jar` no tiene `Main-Class` y `Calculadora` no tiene `main`: `no main manifest attribute`. El CI verifica la imagen de otra forma (JRE presente y la clase dentro del `.jar`).
4. **`docker-compose` v1 ya no está en los runners** (paso 8). Se usa `docker compose` v2, que lee el mismo archivo.
5. **Una continuación de línea mal escapada** (paso 8). Maven recibió la fase `n`. Se vio en el CI y se corrigió en el commit siguiente.
6. **Un servidor con dos nombres** (pasos 5 y 6). Al reemplazar los hosts reales se le puso un nombre al registry y otro al servidor de la app. Eran la misma instancia (`publish` baja de `localhost:5000`), y hoy `push.sh` y `deploy.sh` usan el mismo marcador.

## Qué se puede probar y qué no

| Parte | Cómo se prueba | Resultado esperado |
|---|---|---|
| App y pruebas | `./scripts/verify.sh` o el comando del paso 1 | `Tests run: 6, Failures: 0` |
| Imagen | `./scripts/verify.sh` | `OK: tests en verde, imagen app:local construida y verificada` |
| CI | Actions o `gh run watch <id> --exit-status` | corrida en verde |
| Página | abrirla o `curl -sI` | `200` y las 6 pruebas en verde |
| Push y Deploy | no se pueden probar desde el repo | necesitan la instancia EC2, su registry, el `docker-compose.yml` del servidor y la clave SSH, que no están |
