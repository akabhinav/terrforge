package cmd

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"text/tabwriter"

	"github.com/spf13/cobra"
)

var costEnv string

var costCmd = &cobra.Command{
	Use:   "cost <stack-path>",
	Short: "Estimate infrastructure costs for a stack",
	Long: `Estimate the monthly infrastructure costs for a TerraForge stack.

This command analyzes the resources defined in the stack and provides
cost estimates broken down by resource type. It can also compare the
estimated cost against a configured budget.

The cost estimation:
  - Resolves the full stack configuration
  - Calculates per-resource cost estimates
  - Aggregates by resource type
  - Compares against budget if configured
  - Shows cost trends if historical data is available

Examples:
  # Estimate costs for dev environment
  terraforge cost stacks/my-service

  # Estimate costs for production
  terraforge cost stacks/my-service --env prod

  # Compare dev vs prod costs
  terraforge cost stacks/my-service --env dev
  terraforge cost stacks/my-service --env prod`,
	Args: cobra.ExactArgs(1),
	RunE: runCost,
}

func init() {
	costCmd.Flags().StringVarP(&costEnv, "env", "e", "dev", "target environment (dev, staging, prod)")
	rootCmd.AddCommand(costCmd)
}

// costReport holds the full cost breakdown from the engine.
type costReport struct {
	StackName      string             `json:"stack_name"`
	Environment    string             `json:"environment"`
	MonthlyCost    string             `json:"monthly_cost"`
	HourlyCost     string             `json:"hourly_cost"`
	AnnualCost     string             `json:"annual_cost"`
	Currency       string             `json:"currency"`
	Resources      []resourceCost     `json:"resources"`
	ByType         map[string]string  `json:"by_type"`
	Budget         *budgetComparison  `json:"budget,omitempty"`
}

type resourceCost struct {
	Address     string `json:"address"`
	Type        string `json:"type"`
	MonthlyCost string `json:"monthly_cost"`
	HourlyCost  string `json:"hourly_cost"`
}

type budgetComparison struct {
	MonthlyBudget string `json:"monthly_budget"`
	Remaining     string `json:"remaining"`
	Percentage    float64 `json:"percentage"`
	OverBudget    bool   `json:"over_budget"`
}

func runCost(cmd *cobra.Command, args []string) error {
	stackPath := args[0]

	// Validate stack exists.
	stackFile := filepath.Join(stackPath, "stack.yaml")
	if _, err := os.Stat(stackFile); os.IsNotExist(err) {
		return fmt.Errorf("stack not found: %s", stackFile)
	}

	boldCyan.Printf("Cost Estimation: %s [env=%s]\n", stackPath, costEnv)
	fmt.Println(strings.Repeat("═", 60))
	fmt.Println()

	// Get cost estimate from engine.
	engineArgs := []string{"cost", stackPath, "--env", costEnv, "--format", "json"}
	output, err := runEngine(engineArgs...)
	if err != nil {
		boldRed.Println("Failed to get cost estimate.")
		return fmt.Errorf("cost estimation failed: %w", err)
	}

	var report costReport
	if err := json.Unmarshal(output, &report); err != nil {
		return fmt.Errorf("could not parse cost report: %w", err)
	}

	currency := report.Currency
	if currency == "" {
		currency = "USD"
	}

	// Summary.
	boldWhite.Println("  Cost Summary")
	fmt.Println(strings.Repeat("─", 60))
	fmt.Printf("  Monthly estimate:  %s %s\n", report.MonthlyCost, currency)
	fmt.Printf("  Hourly estimate:   %s %s\n", report.HourlyCost, currency)
	fmt.Printf("  Annual estimate:   %s %s\n", report.AnnualCost, currency)
	fmt.Println()

	// Breakdown by resource type.
	if len(report.ByType) > 0 {
		boldWhite.Println("  Cost by Resource Type")
		fmt.Println(strings.Repeat("─", 60))
		w := tabwriter.NewWriter(os.Stdout, 0, 0, 3, ' ', 0)
		fmt.Fprintf(w, "  RESOURCE TYPE\tMONTHLY COST\t\n")
		fmt.Fprintf(w, "  ─────────────\t────────────\t\n")
		for rtype, cost := range report.ByType {
			fmt.Fprintf(w, "  %s\t%s %s\t\n", rtype, cost, currency)
		}
		w.Flush()
		fmt.Println()
	}

	// Individual resources.
	if len(report.Resources) > 0 {
		boldWhite.Println("  Resource Details")
		fmt.Println(strings.Repeat("─", 60))
		w := tabwriter.NewWriter(os.Stdout, 0, 0, 3, ' ', 0)
		fmt.Fprintf(w, "  RESOURCE\tTYPE\tMONTHLY\t\n")
		fmt.Fprintf(w, "  ────────\t────\t───────\t\n")
		for _, r := range report.Resources {
			fmt.Fprintf(w, "  %s\t%s\t%s\t\n", r.Address, r.Type, r.MonthlyCost)
		}
		w.Flush()
		fmt.Println()
	}

	// Budget comparison.
	if report.Budget != nil {
		b := report.Budget
		boldWhite.Println("  Budget Comparison")
		fmt.Println(strings.Repeat("─", 60))
		fmt.Printf("  Monthly budget:    %s %s\n", b.MonthlyBudget, currency)
		fmt.Printf("  Estimated cost:    %s %s\n", report.MonthlyCost, currency)
		fmt.Printf("  Remaining:         %s %s\n", b.Remaining, currency)
		fmt.Printf("  Usage:             %.1f%%\n", b.Percentage)

		fmt.Println()
		if b.OverBudget {
			boldRed.Println("  WARNING: Estimated cost exceeds budget!")
		} else if b.Percentage > 80 {
			boldYellow.Printf("  NOTICE: Approaching budget limit (%.1f%%)\n", b.Percentage)
		} else {
			boldGreen.Println("  Within budget.")
		}
	}

	fmt.Println()
	return nil
}
