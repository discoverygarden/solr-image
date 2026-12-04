# https://solr.apache.org/guide/8_9/taking-solr-to-production.html
ARG SOLR_VERSION=9.11.0
FROM solr:$SOLR_VERSION
ARG SOLR_VERSION

ENV SOLR_CORE_DIR=${SOLR_HOME}/islandora8

# XXX: Suppress security manager, given:
# - The security manager is slated for removal as of https://openjdk.org/jeps/411
# - We are missing configuration of the security manager to support our JMX agent
ENV SOLR_SECURITY_MANAGER_ENABLED="false"

EXPOSE 8983

COPY --link --chown=${SOLR_UID}:${SOLR_GID} islandora8/. ${SOLR_CORE_DIR}

# renovate: datasource=github-releases depName=dbmdz/solr-ocrhighlighting
ARG SOLR_OCRHIGHLIGHTING_VERSION=0.10.1
ARG SOLR_OCRHIGHLIGHTING_CHECKSUM=sha256:d10b86684004ebeec3d938a64608135e80c1cef58a176dacb9a556f0b5a78823
USER root

ARG SOLR_PATH=/opt/solr-${SOLR_VERSION}
ENV SOLR_HOCR_PLUGIN_PATH=$SOLR_PATH/lib

# extraction,langid,ltr,analysis-extras are required by search_api_solr, so
# let's set 'em by default.
ENV SOLR_MODULES=extraction,langid,ltr,analysis-extras
ADD --link --chown=0:0 --chmod=444 --checksum=$SOLR_OCRHIGHLIGHTING_CHECKSUM \
  https://github.com/dbmdz/solr-ocrhighlighting/releases/download/$SOLR_OCRHIGHLIGHTING_VERSION/solr-ocrhighlighting-$SOLR_OCRHIGHLIGHTING_VERSION.jar \
  $SOLR_HOCR_PLUGIN_PATH/
USER solr

# https://solr.apache.org/guide/8_9/basic-authentication-plugin.html
COPY --link --chown=${SOLR_UID}:${SOLR_GID} solr.in.sh /etc/default/solr.in.sh

COPY --link --chown=${SOLR_UID}:${SOLR_GID} \
  security.json \
  /var/solr/data/security.json

# renovate: datasource=github-release-attachments depName=prometheus/jmx_exporter
ARG JMX_EXPORTER_VERSION=1.4.0
ARG JMX_EXPORTER_DIGEST=sha256:db1492e95a7ee95cd5e0a969875c0d4f0ef6413148d750351a41cc71d775f59a
WORKDIR /jmx
ADD \
  --link \
  --chmod=644 \
  --checksum=$JMX_EXPORTER_DIGEST \
  https://github.com/prometheus/jmx_exporter/releases/download/$JMX_EXPORTER_VERSION/jmx_prometheus_javaagent-$JMX_EXPORTER_VERSION.jar jmx_prometheus_javaagent.jar
COPY --chmod=644 jmx.yml ./

ENV SOLR_OPTS="-javaagent:/jmx/jmx_prometheus_javaagent.jar=3001:/jmx/jmx.yml"

WORKDIR /opt/solr
USER solr
VOLUME ["${SOLR_CORE_DIR}/data"]

# --------------------------------------
# Package manifest: prints every installed package to the build log as
#   DGI-PKG <arch> <type> <name> <version>
# so security checks can read versions from the image build's job log.
# deb lines add the source package and source version, apk lines the origin
# (CVE databases index distro packages by source name); a jar whose file name
# has no version adds Implementation-Version/Bundle-Version from its manifest.
# Keep this as the last step of the final stage.
# --------------------------------------
RUN --mount=type=bind,from=busybox:1.37.0-musl@sha256:f6a95d611e0a8780fabdb2aec43e31275b2720dfefa3e41b16835bfc42454478,source=/bin/busybox,target=/tmp/dgi-bb/busybox a=$(uname -m); \
  dpkg-query -W -f='${Package} ${Version} ${source:Package} ${source:Version}\n' | sed "s/^/DGI-PKG $a deb /"; \
  find / -xdev -name '*.jar' 2>/dev/null | while read -r f; do \
    v=; case "${f##*/}" in *-[0-9]*.jar) ;; *) v=$( ( \
      unzip -p "$f" META-INF/MANIFEST.MF || /tmp/dgi-bb/busybox unzip -p "$f" META-INF/MANIFEST.MF || \
      python3 -c 'import sys, zipfile; sys.stdout.write(zipfile.ZipFile(sys.argv[1]).read("META-INF/MANIFEST.MF").decode("latin-1"))' "$f" || \
      (d=$(mktemp -d) && cd "$d" && jar xf "$f" META-INF/MANIFEST.MF && cat META-INF/MANIFEST.MF; rm -rf "$d") \
      ) 2>/dev/null | tr -d '\r' | awk -F': *' '$1 == "Implementation-Version" && i == "" {i = $2} $1 == "Bundle-Version" && b == "" {b = $2} END {v = (i != "" ? i : b); split(v, t, " "); print t[1]}' );; esac; \
    echo "DGI-PKG $a jar $f${v:+ $v}"; \
  done; \
  j=${JAVA_HOME:-$(dirname "$(dirname "$(readlink -f "$(command -v java)")")")}; \
  [ -f "$j/release" ] && (. "$j/release"; echo "DGI-PKG $a jdk $j ${JAVA_RUNTIME_VERSION:-$JAVA_VERSION} $(echo "${IMPLEMENTOR_VERSION:-$IMPLEMENTOR}" | tr ' ' _)"); \
  true
