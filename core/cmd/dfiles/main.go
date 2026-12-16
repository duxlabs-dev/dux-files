package main

import (
	"os"

	"github.com/duxlabs-dev/dux-files/core/internal/helper"
	"github.com/duxlabs-dev/dux-files/core/internal/qtruntimeembed"
	"github.com/duxlabs-dev/dux-go/log"
	"github.com/duxlabs-dev/dux-go/qtruntime"
)

var (
	Version   = "dev"
	BuildTime = "unknown"
	Commit    = "unknown"
)

func main() {
	helper.UnderPkexec()
	log.SetEnvPrefix("DFILES")
	qtruntime.MaybeRunAndExit(qtruntimeembed.Extract)
	if err := rootCmd.Execute(); err != nil {
		log.Errorf("%v", err)
		os.Exit(1)
	}
}
