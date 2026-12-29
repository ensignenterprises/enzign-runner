// Command enzign-runner-group runs a group on a member's own computer.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"log/slog"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"
	"time"

	"github.com/skip2/go-qrcode"
	"tailscale.com/tailcfg"

	"github.com/ensignenterprises/enzign-runner/server/group"
	"github.com/ensignenterprises/enzign-runner/server/tunnel"
)

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, "enzign-runner-group:", err)
		os.Exit(1)
	}
}

func run() error {
	home, _ := os.UserConfigDir()
	data := flag.String("data", env("GROUP_DATA", filepath.Join(home, "enzign-runner-group")), "folder for the group")
	name := flag.String("name", env("GROUP_NAME", "Our group"), "name of a new group")
	relay := flag.String("relay", env("GROUP_RELAY", ""), "host name of a relay of your own, instead of Tailscale's")
	newHost := flag.Bool("new-host", false, "show an invite for another host, such as after losing a phone")
	debug := flag.Bool("debug", false, "say more")
	flag.Parse()

	level := slog.LevelInfo
	if *debug {
		level = slog.LevelDebug
	}
	log := slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: level}))
	if err := os.MkdirAll(*data, 0o700); err != nil {
		return err
	}
	store, err := group.Open(filepath.Join(*data, "group.db"))
	if err != nil {
		return err
	}
	defer store.Close()
	if saved, err := store.Meta("name"); err != nil {
		return err
	} else if saved == nil {
		if err := store.SetMeta("name", []byte(*name)); err != nil {
			return err
		}
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	starting, cancel := context.WithTimeout(ctx, time.Minute)
	defer cancel()
	service, err := tunnel.Start(starting, store, region(*relay), log)
	if err != nil {
		return err
	}
	log.Info("the group is running")
	hasHost, err := hasHost(store)
	if err == nil && (!hasHost || *newHost) {
		err = invite(starting, service)
	}
	if err != nil {
		return errors.Join(err, service.Close())
	}
	<-ctx.Done()
	log.Info("stopping")
	return service.Close()
}

func hasHost(store *group.Store) (bool, error) {
	members, _, err := store.Members()
	for _, m := range members {
		if m.Host {
			return true, err
		}
	}
	return false, err
}

// invite shows the way in for the host's phone. It goes to the terminal and not
// to the log, because whoever has it becomes a host.
func invite(ctx context.Context, service *tunnel.Service) error {
	link, expires, err := service.Invite(ctx, time.Hour, true)
	if err != nil {
		return err
	}
	code, err := qrcode.New(link, qrcode.Low)
	if err != nil {
		return err
	}
	fmt.Printf("\n%s\nScan this with the host's phone, or open the link on it. Keep it to yourself.\n\n%s\n\nIt works once, until %s. Start again for a new one.\n\n",
		code.ToSmallString(false), link, expires.Local().Format("15:04"))
	return nil
}

func region(host string) *tailcfg.DERPRegion {
	if host == "" {
		return nil
	}
	const id = 900
	return &tailcfg.DERPRegion{
		RegionID: id, RegionCode: "own", RegionName: "Own relay",
		Nodes: []*tailcfg.DERPNode{{Name: "900a", RegionID: id, HostName: host}},
	}
}

func env(name, otherwise string) string {
	if v := os.Getenv(name); v != "" {
		return v
	}
	return otherwise
}
