# The group server. Build it with `docker build -t enzign-runner-group server`.
FROM golang:1.27.5-alpine@sha256:116c17d8c68fa18fe4d06e6701246279c4640780f2b45d91282fa33b3bc8e3b1 AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags "-s -w" -o /out/enzign-runner-group ./cmd/enzign-runner-group
RUN mkdir /out/data

FROM scratch
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/
COPY --from=build /out/enzign-runner-group /
COPY --from=build --chown=1000:1000 /out/data /data
USER 1000:1000
ENV GROUP_DATA=/data
VOLUME /data
ENTRYPOINT ["/enzign-runner-group"]
