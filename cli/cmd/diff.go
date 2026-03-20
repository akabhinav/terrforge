package cmd

import (
	"encoding/json"
	"fmt"
	"strings"

	"github.com/spf13/cobra"
)

var (
	diffEnv1 string
	diffEnv2 string
)

var diffCmd = &cobra.Command{
	Use:   "diff <stack-name>",
	Short: "Compare two environments of the same stack",
	Long: `Compare configuration and resources between two environments of a stack.

This command resolves the stack for both environments and shows the
differences in parameters, resources, and configuration between them.
Useful for auditing environment parity and catching unintentional drift.

The diff shows:
  - Parameter differences (values that vary between environments)
  - Resource differences (resources present in one but not the other)
  - Configuration differences (regions, accounts, etc.)

Examples:
  # Compare dev and staging
  terraforge diff my-service --env1 dev --env2 staging

  # Compare staging and production
  terraforge diff my-service --env1 staging --env2 prod`,
	Args: cobra.ExactArgs(1),
	RunE: runDiff,
}

func init() {
	diffCmd.Flags().StringVar(&diffEnv1, "env1", "", "first environment to compare (required)")
	diffCmd.Flags().StringVar(&diffEnv2, "env2", "", "second environment to compare (required)")
	_ = diffCmd.MarkFlagRequired("env1")
	_ = diffCmd.MarkFlagRequired("env2")
	rootCmd.AddCommand(diffCmd)
}

// diffResult holds the comparison output from the engine.
type diffResult struct {
	Env1       string          `json:"env1"`
	Env2       string          `json:"env2"`
	Parameters []paramDiff     `json:"parameters"`
	Resources  []resourceDiff  `json:"resources"`
	Config     []configDiff    `json:"config"`
}

type paramDiff struct {
	Name      string `json:"name"`
	Env1Value string `json:"env1_value"`
	Env2Value string `json:"env2_value"`
}

type resourceDiff struct {
	Address string `json:"address"`
	Type    string `json:"type"`
	Status  string `json:"status"` // only_env1, only_env2, different
	Detail  string `json:"detail,omitempty"`
}

type configDiff struct {
	Key       string `json:"key"`
	Env1Value string `json:"env1_value"`
	Env2Value string `json:"env2_value"`
}

func runDiff(cmd *cobra.Command, args []string) error {
	stackName := args[0]

	if diffEnv1 == diffEnv2 {
		return fmt.Errorf("env1 and env2 must be different (both are '%s')", diffEnv1)
	}

	boldCyan.Printf("Comparing environments: %s vs %s\n", diffEnv1, diffEnv2)
	boldCyan.Printf("Stack: %s\n", stackName)
	fmt.Println(strings.Repeat("─", 60))
	fmt.Println()

	// Invoke the engine to perform the diff.
	engineArgs := []string{"diff", stackName, "--env1", diffEnv1, "--env2", diffEnv2}
	output, err := runEngine(engineArgs...)
	if err != nil {
		boldRed.Println("Failed to compute diff.")
		return fmt.Errorf("engine diff failed: %w", err)
	}

	var result diffResult
	if err := json.Unmarshal(output, &result); err != nil {
		return fmt.Errorf("could not parse diff result: %w", err)
	}

	hasDiffs := false

	// Configuration differences.
	if len(result.Config) > 0 {
		hasDiffs = true
		boldWhite.Println("Configuration Differences:")
		fmt.Println(strings.Repeat("─", 60))
		for _, c := range result.Config {
			boldYellow.Printf("  ~ %s\n", c.Key)
			boldRed.Printf("    - [%s] %s\n", diffEnv1, c.Env1Value)
			boldGreen.Printf("    + [%s] %s\n", diffEnv2, c.Env2Value)
		}
		fmt.Println()
	}

	// Parameter differences.
	if len(result.Parameters) > 0 {
		hasDiffs = true
		boldWhite.Println("Parameter Differences:")
		fmt.Println(strings.Repeat("─", 60))
		for _, p := range result.Parameters {
			boldYellow.Printf("  ~ %s\n", p.Name)
			boldRed.Printf("    - [%s] %s\n", diffEnv1, p.Env1Value)
			boldGreen.Printf("    + [%s] %s\n", diffEnv2, p.Env2Value)
		}
		fmt.Println()
	}

	// Resource differences.
	if len(result.Resources) > 0 {
		hasDiffs = true
		boldWhite.Println("Resource Differences:")
		fmt.Println(strings.Repeat("─", 60))
		for _, r := range result.Resources {
			switch r.Status {
			case "only_env1":
				boldRed.Printf("  - [%s only] %s (%s)\n", diffEnv1, r.Address, r.Type)
			case "only_env2":
				boldGreen.Printf("  + [%s only] %s (%s)\n", diffEnv2, r.Address, r.Type)
			case "different":
				boldYellow.Printf("  ~ %s (%s)\n", r.Address, r.Type)
				if r.Detail != "" {
					dimWhite.Printf("    %s\n", r.Detail)
				}
			}
		}
		fmt.Println()
	}

	if !hasDiffs {
		boldGreen.Println("No differences found between environments.")
	}

	// Summary.
	fmt.Println(strings.Repeat("─", 60))
	total := len(result.Config) + len(result.Parameters) + len(result.Resources)
	fmt.Printf("Total differences: %d\n", total)

	return nil
}
