package cmd

import (
	"fmt"
	"os"

	"github.com/fatih/color"
	"github.com/spf13/cobra"
	"github.com/spf13/viper"
)

var (
	// Version is set at build time via ldflags.
	Version = "0.1.0"

	cfgFile    string
	verbose    bool
	localstack bool
)

// Color helpers used across all commands.
var (
	boldWhite  = color.New(color.Bold, color.FgWhite)
	boldGreen  = color.New(color.Bold, color.FgGreen)
	boldRed    = color.New(color.Bold, color.FgRed)
	boldYellow = color.New(color.Bold, color.FgYellow)
	boldCyan   = color.New(color.Bold, color.FgCyan)
	dimWhite   = color.New(color.Faint, color.FgWhite)
)

var rootCmd = &cobra.Command{
	Use:   "terraforge",
	Short: "TerraForge - Schema-driven Terraform platform",
	Long: `TerraForge - Schema-driven Terraform platform

TerraForge is a CLI tool that simplifies Terraform infrastructure management
through schema-driven blueprints, addons, and environment-aware configuration.

It provides:
  - Blueprint-based stack scaffolding
  - Multi-environment support (dev, staging, prod)
  - Cost estimation and policy checks
  - Catalog of reusable infrastructure blueprints and addons
  - Upgrade management for blueprint versions
  - Environment diff for comparing configurations
  - LocalStack integration for local development

Examples:
  # Initialize a new stack from a blueprint
  terraforge init my-service --blueprint web-api

  # Plan changes for a stack
  terraforge plan stacks/my-service --env dev

  # Apply changes with auto-approve
  terraforge apply stacks/my-service --env prod --auto-approve

  # Use LocalStack for local development
  terraforge plan stacks/my-service --env dev --localstack

  # List available blueprints
  terraforge catalog list`,
	Version: Version,
	PersistentPreRun: func(cmd *cobra.Command, args []string) {
		if localstack {
			printLocalStackBanner()
		}
	},
}

// Execute runs the root command.
func Execute() error {
	return rootCmd.Execute()
}

func init() {
	cobra.OnInitialize(initConfig)

	rootCmd.PersistentFlags().StringVar(&cfgFile, "config", "", "config file (default is ./terraforge.yaml)")
	rootCmd.PersistentFlags().BoolVarP(&verbose, "verbose", "v", false, "enable verbose output")
	rootCmd.PersistentFlags().BoolVar(&localstack, "localstack", false, "use LocalStack endpoints (http://localhost:4566)")

	// Bind flags to viper.
	_ = viper.BindPFlag("verbose", rootCmd.PersistentFlags().Lookup("verbose"))
	_ = viper.BindPFlag("localstack", rootCmd.PersistentFlags().Lookup("localstack"))
}

func initConfig() {
	if cfgFile != "" {
		viper.SetConfigFile(cfgFile)
	} else {
		viper.SetConfigName("terraforge")
		viper.SetConfigType("yaml")
		viper.AddConfigPath(".")
		viper.AddConfigPath("$HOME/.terraforge")
	}

	viper.SetEnvPrefix("TERRAFORGE")
	viper.AutomaticEnv()

	if err := viper.ReadInConfig(); err == nil {
		if verbose {
			dimWhite.Fprintf(os.Stderr, "Using config file: %s\n", viper.ConfigFileUsed())
		}
	}
}

func printLocalStackBanner() {
	fmt.Println()
	boldYellow.Println("  ┌─────────────────────────────────┐")
	boldYellow.Println("  │        [LocalStack Mode]        │")
	boldYellow.Println("  │  Endpoint: localhost:4566        │")
	boldYellow.Println("  │  Credentials: test/test          │")
	boldYellow.Println("  │  Validation: skipped             │")
	boldYellow.Println("  └─────────────────────────────────┘")
	fmt.Println()
}

// getLocalStackEnv returns environment variables for LocalStack mode.
func getLocalStackEnv() []string {
	return []string{
		"AWS_ENDPOINT_URL=http://localhost:4566",
		"AWS_ACCESS_KEY_ID=test",
		"AWS_SECRET_ACCESS_KEY=test",
		"AWS_DEFAULT_REGION=us-east-1",
		"TF_VAR_aws_endpoint=http://localhost:4566",
	}
}
