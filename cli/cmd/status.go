package cmd

import (
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"text/tabwriter"

	"github.com/spf13/cobra"
)

var statusCmd = &cobra.Command{
	Use:   "status",
	Short: "Show health and status across all stacks",
	Long: `Display a comprehensive health overview of all TerraForge stacks.

This command scans all stacks and reports:
  - Version health: which stacks are up to date, behind, or deprecated
  - Upcoming deprecations: blueprint versions that will be removed soon
  - Drift status: stacks where the actual state differs from configuration

This is useful for maintaining infrastructure hygiene and planning upgrades.

Examples:
  # Show status of all stacks
  terraforge status

  # Show status with verbose details
  terraforge status --verbose`,
	RunE: runStatus,
}

func init() {
	rootCmd.AddCommand(statusCmd)
}

// statusReport holds the full status overview.
type statusReport struct {
	Stacks       []stackStatus     `json:"stacks"`
	Deprecations []deprecationInfo `json:"deprecations"`
	DriftStatus  []driftInfo       `json:"drift_status"`
}

type stackStatus struct {
	Name             string `json:"name"`
	Blueprint        string `json:"blueprint"`
	CurrentVersion   string `json:"current_version"`
	LatestVersion    string `json:"latest_version"`
	VersionStatus    string `json:"version_status"` // current, behind, deprecated
	Environments     int    `json:"environments"`
	LastApply        string `json:"last_apply,omitempty"`
}

type deprecationInfo struct {
	Blueprint  string `json:"blueprint"`
	Version    string `json:"version"`
	Deadline   string `json:"deadline"`
	Stacks     []string `json:"affected_stacks"`
	Replacement string `json:"replacement"`
}

type driftInfo struct {
	Stack       string `json:"stack"`
	Environment string `json:"environment"`
	DriftType   string `json:"drift_type"` // none, config, state
	Details     string `json:"details"`
}

func runStatus(cmd *cobra.Command, args []string) error {
	boldCyan.Println("TerraForge Status Overview")
	fmt.Println(strings.Repeat("═", 70))
	fmt.Println()

	// Get status from engine.
	output, err := runEngine("status", "--format", "json")
	if err != nil {
		boldYellow.Println("Engine unavailable. Showing local status only.")
		fmt.Println()
		return showLocalStatus()
	}

	var report statusReport
	if err := json.Unmarshal(output, &report); err != nil {
		return fmt.Errorf("could not parse status report: %w", err)
	}

	// Stack health.
	if len(report.Stacks) > 0 {
		boldWhite.Println("Stack Version Health")
		fmt.Println(strings.Repeat("─", 70))

		w := tabwriter.NewWriter(os.Stdout, 0, 0, 3, ' ', 0)
		boldWhite.Fprintf(w, "STACK\tBLUEPRINT\tCURRENT\tLATEST\tSTATUS\tENVS\t\n")
		fmt.Fprintf(w, "─────\t─────────\t───────\t──────\t──────\t────\t\n")

		for _, s := range report.Stacks {
			var statusStr string
			switch s.VersionStatus {
			case "current":
				statusStr = boldGreen.Sprint("current")
			case "behind":
				statusStr = boldYellow.Sprint("behind")
			case "deprecated":
				statusStr = boldRed.Sprint("DEPRECATED")
			default:
				statusStr = s.VersionStatus
			}
			fmt.Fprintf(w, "%s\t%s\t%s\t%s\t%s\t%d\t\n",
				s.Name, s.Blueprint, s.CurrentVersion, s.LatestVersion, statusStr, s.Environments)
		}
		w.Flush()
		fmt.Println()
	}

	// Upcoming deprecations.
	if len(report.Deprecations) > 0 {
		boldRed.Println("Upcoming Deprecations")
		fmt.Println(strings.Repeat("─", 70))
		for _, d := range report.Deprecations {
			boldRed.Printf("  %s@%s - deadline: %s\n", d.Blueprint, d.Version, d.Deadline)
			fmt.Printf("    Replacement: %s\n", d.Replacement)
			fmt.Printf("    Affected stacks: %s\n", strings.Join(d.Stacks, ", "))
			fmt.Println()
		}
	} else {
		boldGreen.Println("No upcoming deprecations.")
		fmt.Println()
	}

	// Drift status.
	if len(report.DriftStatus) > 0 {
		hasDrift := false
		for _, d := range report.DriftStatus {
			if d.DriftType != "none" {
				hasDrift = true
				break
			}
		}

		if hasDrift {
			boldYellow.Println("Drift Detected")
			fmt.Println(strings.Repeat("─", 70))
			for _, d := range report.DriftStatus {
				if d.DriftType == "none" {
					continue
				}
				switch d.DriftType {
				case "config":
					boldYellow.Printf("  ~ %s [%s]: Configuration drift\n", d.Stack, d.Environment)
				case "state":
					boldRed.Printf("  ! %s [%s]: State drift\n", d.Stack, d.Environment)
				}
				if d.Details != "" {
					dimWhite.Printf("    %s\n", d.Details)
				}
			}
			fmt.Println()
			dimWhite.Println("Run 'terraforge plan <stack> --env <env>' to see details.")
		} else {
			boldGreen.Println("No drift detected across all stacks.")
		}
	} else {
		dimWhite.Println("Drift detection: no data available.")
	}

	fmt.Println()
	return nil
}

// showLocalStatus scans the stacks directory for basic status info.
func showLocalStatus() error {
	stacksDir := "stacks"
	entries, err := os.ReadDir(stacksDir)
	if err != nil {
		if os.IsNotExist(err) {
			dimWhite.Println("No stacks directory found.")
			dimWhite.Println("Run 'terraforge init <name> --blueprint <bp>' to create your first stack.")
			return nil
		}
		return fmt.Errorf("failed to read stacks directory: %w", err)
	}

	if len(entries) == 0 {
		dimWhite.Println("No stacks found.")
		dimWhite.Println("Run 'terraforge init <name> --blueprint <bp>' to create your first stack.")
		return nil
	}

	boldWhite.Println("Local Stacks")
	fmt.Println(strings.Repeat("─", 50))

	w := tabwriter.NewWriter(os.Stdout, 0, 0, 3, ' ', 0)
	boldWhite.Fprintf(w, "STACK\tHAS CONFIG\t\n")
	fmt.Fprintf(w, "─────\t──────────\t\n")

	for _, entry := range entries {
		if !entry.IsDir() {
			continue
		}
		configPath := fmt.Sprintf("%s/%s/stack.yaml", stacksDir, entry.Name())
		hasConfig := "no"
		if _, err := os.Stat(configPath); err == nil {
			hasConfig = "yes"
		}
		fmt.Fprintf(w, "%s\t%s\t\n", entry.Name(), hasConfig)
	}
	w.Flush()

	fmt.Println()
	dimWhite.Println("For full status (version health, drift, deprecations), ensure the engine is running.")
	return nil
}
