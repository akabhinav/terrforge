package cmd

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"github.com/spf13/cobra"
)

var (
	planEnv    string
	planOutput string
)

var planCmd = &cobra.Command{
	Use:   "plan <stack-path>",
	Short: "Generate and display a Terraform execution plan",
	Long: `Generate a Terraform execution plan for a TerraForge stack.

This command performs the following steps:
  1. Resolves the stack.yaml through the TerraForge engine
  2. Generates a Terraform workspace with resolved configuration
  3. Runs 'terraform plan' on the generated workspace
  4. Displays a summary with resource counts
  5. Shows cost estimation for the planned resources
  6. Runs policy checks against organizational rules

When --localstack is set, the plan targets LocalStack endpoints instead of
real AWS, making it safe for local development and testing.

Examples:
  # Plan changes for dev environment
  terraforge plan stacks/my-service --env dev

  # Plan with LocalStack
  terraforge plan stacks/my-service --env dev --localstack

  # Save the plan to a file
  terraforge plan stacks/my-service --env dev --output plan.tfplan

  # Plan for production (with extra policy checks)
  terraforge plan stacks/my-service --env prod`,
	Args: cobra.ExactArgs(1),
	RunE: runPlan,
}

func init() {
	planCmd.Flags().StringVarP(&planEnv, "env", "e", "dev", "target environment (dev, staging, prod)")
	planCmd.Flags().StringVarP(&planOutput, "output", "o", "", "save plan to file")
	rootCmd.AddCommand(planCmd)
}

// planSummary represents the parsed output from the engine's plan phase.
type planSummary struct {
	Add       int                `json:"add"`
	Change    int                `json:"change"`
	Destroy   int                `json:"destroy"`
	Resources []plannedResource  `json:"resources"`
	Cost      *costEstimate      `json:"cost,omitempty"`
	Policies  []policyCheckResult `json:"policies,omitempty"`
}

type plannedResource struct {
	Address string `json:"address"`
	Action  string `json:"action"`
	Type    string `json:"type"`
}

type costEstimate struct {
	MonthlyCost    string            `json:"monthly_cost"`
	HourlyCost     string            `json:"hourly_cost"`
	ByResourceType map[string]string `json:"by_resource_type,omitempty"`
}

type policyCheckResult struct {
	Name   string `json:"name"`
	Status string `json:"status"` // pass, warn, fail
	Msg    string `json:"message"`
}

func runPlan(cmd *cobra.Command, args []string) error {
	stackPath := args[0]

	// Validate stack path exists.
	stackFile := filepath.Join(stackPath, "stack.yaml")
	if _, err := os.Stat(stackFile); os.IsNotExist(err) {
		return fmt.Errorf("stack not found: %s\nRun 'terraforge init' to create a new stack", stackFile)
	}

	env := buildEnv()

	boldCyan.Printf("Planning stack: %s [env=%s]\n", stackPath, planEnv)
	fmt.Println(strings.Repeat("─", 50))
	fmt.Println()

	// Step 1: Resolve through engine.
	boldWhite.Println("Resolving stack configuration...")
	resolveArgs := []string{"resolve", stackPath, "--env", planEnv}
	if localstack {
		resolveArgs = append(resolveArgs, "--localstack")
	}
	output, err := runEngineWithEnv(env, resolveArgs...)
	if err != nil {
		boldRed.Println("Resolution failed!")
		return fmt.Errorf("failed to resolve stack: %w", err)
	}
	boldGreen.Println("  Resolution complete.")
	fmt.Println()

	// Step 2: Determine workspace directory.
	workDir := filepath.Join(".terraforge", "workspaces", filepath.Base(stackPath), planEnv)

	// Step 3: Run terraform init.
	boldWhite.Println("Initializing Terraform workspace...")
	initArgs := []string{"init", "-input=false"}
	if err := runTerraform(workDir, env, initArgs...); err != nil {
		return fmt.Errorf("terraform init failed: %w", err)
	}
	boldGreen.Println("  Terraform initialized.")
	fmt.Println()

	// Step 4: Run terraform plan.
	boldWhite.Println("Running Terraform plan...")
	tfPlanArgs := []string{"plan", "-input=false", "-no-color"}
	if planOutput != "" {
		tfPlanArgs = append(tfPlanArgs, "-out="+planOutput)
	}
	if err := runTerraform(workDir, env, tfPlanArgs...); err != nil {
		return fmt.Errorf("terraform plan failed: %w", err)
	}
	fmt.Println()

	// Step 5: Parse and display summary from engine.
	boldWhite.Println("Fetching plan summary...")
	summaryArgs := []string{"plan-summary", stackPath, "--env", planEnv}
	summaryOutput, err := runEngineWithEnv(env, summaryArgs...)
	if err != nil {
		if verbose {
			dimWhite.Fprintf(os.Stderr, "Could not fetch plan summary: %v\n", err)
		}
	} else {
		displayPlanSummary(summaryOutput)
	}

	// Step 6: Cost estimate.
	fmt.Println()
	boldWhite.Println("Cost Estimation")
	fmt.Println(strings.Repeat("─", 50))
	costArgs := []string{"cost", stackPath, "--env", planEnv}
	costOutput, err := runEngineWithEnv(env, costArgs...)
	if err != nil {
		dimWhite.Println("  Cost estimation unavailable (engine not reachable)")
	} else {
		displayCostFromOutput(costOutput)
	}

	// Step 7: Policy checks.
	fmt.Println()
	boldWhite.Println("Policy Checks")
	fmt.Println(strings.Repeat("─", 50))
	policyArgs := []string{"policy-check", stackPath, "--env", planEnv}
	policyOutput, err := runEngineWithEnv(env, policyArgs...)
	if err != nil {
		dimWhite.Println("  Policy checks unavailable (engine not reachable)")
	} else {
		displayPolicyResults(policyOutput)
	}

	fmt.Println()
	if planOutput != "" {
		boldGreen.Printf("Plan saved to: %s\n", planOutput)
		fmt.Printf("Apply with: terraforge apply %s --env %s\n", stackPath, planEnv)
	}

	_ = output
	return nil
}

func displayPlanSummary(data []byte) {
	var summary planSummary
	if err := json.Unmarshal(data, &summary); err != nil {
		if verbose {
			dimWhite.Fprintf(os.Stderr, "Could not parse plan summary: %v\n", err)
		}
		return
	}

	fmt.Println()
	fmt.Println(strings.Repeat("─", 50))
	boldWhite.Println("Plan Summary")
	fmt.Println(strings.Repeat("─", 50))

	if summary.Add > 0 {
		boldGreen.Printf("  + %d to add\n", summary.Add)
	}
	if summary.Change > 0 {
		boldYellow.Printf("  ~ %d to change\n", summary.Change)
	}
	if summary.Destroy > 0 {
		boldRed.Printf("  - %d to destroy\n", summary.Destroy)
	}

	if len(summary.Resources) > 0 {
		fmt.Println()
		boldWhite.Println("  Resources:")
		for _, r := range summary.Resources {
			switch r.Action {
			case "create":
				boldGreen.Printf("    + %s\n", r.Address)
			case "update":
				boldYellow.Printf("    ~ %s\n", r.Address)
			case "delete":
				boldRed.Printf("    - %s\n", r.Address)
			default:
				fmt.Printf("    ? %s (%s)\n", r.Address, r.Action)
			}
		}
	}
}

func displayCostFromOutput(data []byte) {
	var cost costEstimate
	if err := json.Unmarshal(data, &cost); err != nil {
		dimWhite.Println("  Could not parse cost estimate")
		return
	}

	fmt.Printf("  Monthly estimate: %s\n", cost.MonthlyCost)
	fmt.Printf("  Hourly estimate:  %s\n", cost.HourlyCost)

	if len(cost.ByResourceType) > 0 {
		fmt.Println()
		boldWhite.Println("  Breakdown by resource type:")
		for rtype, amount := range cost.ByResourceType {
			fmt.Printf("    %-30s %s/mo\n", rtype, amount)
		}
	}
}

func displayPolicyResults(data []byte) {
	var policies []policyCheckResult
	if err := json.Unmarshal(data, &policies); err != nil {
		dimWhite.Println("  Could not parse policy results")
		return
	}

	allPassed := true
	for _, p := range policies {
		switch p.Status {
		case "pass":
			boldGreen.Printf("  PASS  %s\n", p.Name)
		case "warn":
			boldYellow.Printf("  WARN  %s: %s\n", p.Name, p.Msg)
		case "fail":
			boldRed.Printf("  FAIL  %s: %s\n", p.Name, p.Msg)
			allPassed = false
		}
	}

	if !allPassed {
		fmt.Println()
		boldRed.Println("  Some policy checks failed. Apply will be blocked.")
	}
}
