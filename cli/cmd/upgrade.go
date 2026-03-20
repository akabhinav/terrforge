package cmd

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"github.com/spf13/cobra"
	"gopkg.in/yaml.v3"
)

var (
	upgradeBlueprintVersion string
	upgradeDryRun           bool
)

var upgradeCmd = &cobra.Command{
	Use:   "upgrade <stack-name>",
	Short: "Upgrade a stack to a newer blueprint version",
	Long: `Upgrade a stack's blueprint to a newer version.

This command checks for available upgrades and applies them to the stack's
stack.yaml configuration. It can show what would change before applying.

The upgrade process:
  1. Reads the current stack.yaml
  2. Checks for newer blueprint versions available in the catalog
  3. Shows a diff of what parameters or configuration would change
  4. Applies the upgrade (unless --dry-run is set)

Use --dry-run to preview changes without modifying files.

Examples:
  # Check for and apply upgrades
  terraforge upgrade my-service

  # Upgrade to a specific version
  terraforge upgrade my-service --blueprint-version 2.1.0

  # Preview what would change without applying
  terraforge upgrade my-service --dry-run`,
	Args: cobra.ExactArgs(1),
	RunE: runUpgrade,
}

func init() {
	upgradeCmd.Flags().StringVar(&upgradeBlueprintVersion, "blueprint-version", "", "target blueprint version (default: latest)")
	upgradeCmd.Flags().BoolVar(&upgradeDryRun, "dry-run", false, "show what would change without applying")
	rootCmd.AddCommand(upgradeCmd)
}

// upgradeInfo holds the response from the engine about available upgrades.
type upgradeInfo struct {
	CurrentVersion string           `json:"current_version"`
	LatestVersion  string           `json:"latest_version"`
	TargetVersion  string           `json:"target_version"`
	UpgradeAvail   bool             `json:"upgrade_available"`
	Changes        []upgradeChange  `json:"changes"`
	Breaking       []breakingChange `json:"breaking_changes,omitempty"`
}

type upgradeChange struct {
	Field    string `json:"field"`
	OldValue string `json:"old_value"`
	NewValue string `json:"new_value"`
	Action   string `json:"action"` // added, removed, changed
}

type breakingChange struct {
	Description string `json:"description"`
	Migration   string `json:"migration"`
}

func runUpgrade(cmd *cobra.Command, args []string) error {
	stackName := args[0]
	stackDir := filepath.Join("stacks", stackName)
	stackFile := filepath.Join(stackDir, "stack.yaml")

	// Check stack exists.
	if _, err := os.Stat(stackFile); os.IsNotExist(err) {
		return fmt.Errorf("stack not found: %s\nMake sure you're using the stack name, not the full path", stackFile)
	}

	// Read current stack config.
	data, err := os.ReadFile(stackFile)
	if err != nil {
		return fmt.Errorf("failed to read stack.yaml: %w", err)
	}

	var stack stackConfig
	if err := yaml.Unmarshal(data, &stack); err != nil {
		return fmt.Errorf("failed to parse stack.yaml: %w", err)
	}

	if upgradeDryRun {
		boldCyan.Printf("Upgrade check (dry-run): %s\n", stackName)
	} else {
		boldCyan.Printf("Upgrading stack: %s\n", stackName)
	}
	fmt.Println(strings.Repeat("─", 50))
	fmt.Println()

	fmt.Printf("  Current blueprint: %s@%s\n", stack.Blueprint.Name, stack.Blueprint.Version)

	// Ask engine for upgrade info.
	engineArgs := []string{"upgrade", "check", stack.Blueprint.Name, "--current", stack.Blueprint.Version}
	if upgradeBlueprintVersion != "" {
		engineArgs = append(engineArgs, "--target", upgradeBlueprintVersion)
	}
	output, err := runEngine(engineArgs...)
	if err != nil {
		boldYellow.Println("\n  Engine unavailable. Cannot check for upgrades remotely.")
		dimWhite.Println("  To upgrade manually, edit stack.yaml and update the blueprint version.")
		return nil
	}

	var info upgradeInfo
	if err := json.Unmarshal(output, &info); err != nil {
		return fmt.Errorf("could not parse upgrade info: %w", err)
	}

	if !info.UpgradeAvail {
		boldGreen.Printf("\n  Already up to date! (version %s)\n\n", info.CurrentVersion)
		return nil
	}

	fmt.Printf("  Available upgrade: %s -> %s\n\n", info.CurrentVersion, info.TargetVersion)

	// Show changes.
	if len(info.Changes) > 0 {
		boldWhite.Println("  Changes:")
		for _, c := range info.Changes {
			switch c.Action {
			case "added":
				boldGreen.Printf("    + %s: %s\n", c.Field, c.NewValue)
			case "removed":
				boldRed.Printf("    - %s: %s\n", c.Field, c.OldValue)
			case "changed":
				boldYellow.Printf("    ~ %s: %s -> %s\n", c.Field, c.OldValue, c.NewValue)
			}
		}
		fmt.Println()
	}

	// Show breaking changes.
	if len(info.Breaking) > 0 {
		boldRed.Println("  BREAKING CHANGES:")
		for _, b := range info.Breaking {
			boldRed.Printf("    ! %s\n", b.Description)
			dimWhite.Printf("      Migration: %s\n", b.Migration)
		}
		fmt.Println()
	}

	if upgradeDryRun {
		boldYellow.Println("  Dry-run mode: no changes applied.")
		fmt.Println("  Remove --dry-run to apply the upgrade.")
		return nil
	}

	// Apply upgrade.
	stack.Blueprint.Version = info.TargetVersion
	newData, err := yaml.Marshal(&stack)
	if err != nil {
		return fmt.Errorf("failed to marshal updated stack: %w", err)
	}

	header := fmt.Sprintf("# TerraForge Stack Configuration\n# Blueprint: %s (upgraded to %s)\n# Upgraded by: terraforge upgrade\n---\n",
		stack.Blueprint.Name, info.TargetVersion)

	if err := os.WriteFile(stackFile, []byte(header+string(newData)), 0644); err != nil {
		return fmt.Errorf("failed to write updated stack.yaml: %w", err)
	}

	fmt.Println(strings.Repeat("─", 50))
	boldGreen.Printf("  Upgrade applied: %s -> %s\n", info.CurrentVersion, info.TargetVersion)
	fmt.Println()
	dimWhite.Printf("  Run 'terraforge validate %s' to verify the upgrade.\n", stackDir)
	dimWhite.Printf("  Run 'terraforge plan %s --env dev' to see infrastructure changes.\n", stackDir)

	return nil
}
