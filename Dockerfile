# Multi-stage build: the jar is compiled inside Docker, so the NAS can build
# straight from a source checkout. Previously Jenkins ran `./gradlew bootJar`
# on the host and this Dockerfile only did `COPY build/libs/...` -- with
# Jenkins gone nothing produced that jar, so the build stage lives here now.

# ---- build: compiles the Spring Boot fat jar ----
# gradle:8.5-jdk17 matches gradle/wrapper/gradle-wrapper.properties (8.5), and
# using the image's own gradle skips both the wrapper download and the fact
# that gradlew is checked in non-executable (mode 100644).
FROM gradle:8.5-jdk17 AS build
WORKDIR /src

# Dependencies first so a source-only change doesn't re-resolve them.
COPY build.gradle settings.gradle ./
RUN gradle --no-daemon dependencies > /dev/null 2>&1 || true

COPY src ./src
RUN gradle --no-daemon clean bootJar

# ---- runtime ----
# eclipse-temurin, not openjdk: the `openjdk` Docker Hub images are deprecated
# and no longer updated. -jammy rather than -alpine because the alpine tag is
# published for amd64 only, so it cannot be built or tested on an arm64 Mac.
FROM eclipse-temurin:17-jre-jammy
WORKDIR /app
COPY --from=build /src/build/libs/pua-0.0.1-SNAPSHOT.jar app.jar
EXPOSE 8080
ENTRYPOINT ["java","-jar","/app/app.jar"]
