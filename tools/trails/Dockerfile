# What build.py needs besides Python: osmium reads OpenStreetMap files, and
# pmtiles cuts a region out of the world map.
FROM debian:trixie-slim
RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates curl osmium-tool \
  && rm -rf /var/lib/apt/lists/*
RUN curl -fsSLo /tmp/pmtiles.tgz https://github.com/protomaps/go-pmtiles/releases/download/v1.31.2/go-pmtiles_1.31.2_Linux_x86_64.tar.gz \
  && echo "3ed7dbf4ec2e6dfe5e25b6f70d1ffc932729f93c86db353bf514dd71010a312f  /tmp/pmtiles.tgz" | sha256sum -c - \
  && tar -xzf /tmp/pmtiles.tgz -C /usr/local/bin pmtiles \
  && rm /tmp/pmtiles.tgz
