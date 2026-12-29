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
	newHost := flag.Bool("new-host", false, "make an invite for a phone that takes the host's place, such as after losing it")
	show := flag.Bool("show-invite", false, "show the host's invite of the server that is running, and stop")
	debug := flag.Bool("debug", false, "say more")
	flag.Parse()

	invitePath := filepath.Join(*data, "host-invite.txt")
	if *show {
		return showInvite(invitePath)
	}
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
		err = invite(starting, service, invitePath, log)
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

// invite makes the way in for the host's phone. Whoever has it becomes the host,
// so it only goes to a file that this user can read. Nothing prints it unasked:
// even what looks like a terminal can end up in a log, such as in Docker.
func invite(ctx context.Context, service *tunnel.Service, path string, log *slog.Logger) error {
	link, _, over, err := service.InviteHost(ctx, time.Hour)
	if err != nil {
		return err
	}
	// A new file, because an old one could be open to others.
	file, err := os.CreateTemp(filepath.Dir(path), ".invite-")
	if err != nil {
		return err
	}
	_, err = file.WriteString(link)
	if err := errors.Join(err, file.Close()); err != nil {
		_ = os.Remove(file.Name())
		return err
	}
	if err := os.Rename(file.Name(), path); err != nil {
		_ = os.Remove(file.Name())
		return err
	}
	go func() {
		<-over
		_ = os.Remove(path)
	}()
	log.Info("run this with -show-invite in another terminal to see the invite for the host's phone")
	return nil
}

func showInvite(path string) error {
	link, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return errors.New("there is no open invite for a host; start the server with -new-host for one")
	}
	if err != nil {
		return err
	}
	code, err := qrcode.New(string(link), qrcode.Low)
	if err != nil {
		return err
	}
	fmt.Printf("\n%s\nScan this with the host's phone, or open the link on it. Keep it to yourself.\nIt works once, for an hour.\n\n%s\n\n", code.ToSmallString(false), link)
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
