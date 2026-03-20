package cmd

import (
	"bufio"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"github.com/spf13/cobra"
)

var (
	applyEnv         string
	applyAutoApprove bool
)

var applyCmd = &cobra.Command{
	Use:   "apply <stack-path>",
	Short: "Apply Terraform changes for a stack",
	Long: `Apply the Terraform execution plan for a TerraForge stack.

This command resolves the stack configuration, generates a Terraform workspace,
and runs 'terraform apply'. Unless --auto-approve is set, it will prompt for
confirmation before making changes.

The apply process:
  1. Resolves stack.yaml through the TerraForge engine
  2. Generates a Terraform workspace
  3. Runs terraform init and plan
  4. Prompts for confirmation (unless --auto-approve)
  5. Applies the changes
  6. Reports results

When --localstack is set, applies against LocalStack endpoints for safe
local development.

Examples:
  # Apply changes to dev with confirmation prompt
  terraforge apply stacks/my-service --env dev

  # Apply to production with auto-approve (CI/CD)
  terraforge apply stacks/my-service --env prod --auto-approve

  # Apply with LocalStack
  terraforge apply stacks/my-service --env dev --localstack`,
	Args: cobra.ExactArgs(1),
	RunE: runApply,
}

func init() {
	applyCmd.Flags().StringVarP(&applyEnv, "env", "e", "dev", "target environment (dev, staging, prod)")
	applyCmd.Flags().BoolVar(&applyAutoApprove, "auto-approve", false, "skip interactive approval")
	rootCmd.AddCommand(applyCmd)
}

func runApply(cmd *cobra.Command, args []string) error {
	stackPath := args[0]

	// Validate stack path exists.
	stackFile := filepath.Join(stackPath, "stack.yaml")
	if _, err := os.Stat(stackFile); os.IsNotExist(err) {
		return fmt.Errorf("stack not found: %s\nRun 'terraforge init' to create a new stack", stackFile)
	}

	env := buildEnv()

	boldCyan.Printf("Applying stack: %s [env=%s]\n", stackPath, applyEnv)
	fmt.Println(strings.Repeat("─", 50))
	fmt.Println()

	// Step 1: Resolve through engine.
	boldWhite.Println("Resolving stack configuration...")
	resolveArgs := []string{"resolve", stackPath, "--env", applyEnv}
	if localstack {
		resolveArgs = append(resolveArgs, "--localstack")
	}
	if _, err := runEngineWithEnv(env, resolveArgs...); err != nil {
		boldRed.Println("Resolution failed!")
		return fmt.Errorf("failed to resolve stack: %w", err)
	}
	boldGreen.Println("  Resolution complete.")
	fmt.Println()

	// Step 2: Determine workspace directory.
	workDir := filepath.Join(".terraforge", "workspaces", filepath.Base(stackPath), applyEnv)

	// Step 3: Run terraform init.
	boldWhite.Println("Initializing Terraform workspace...")
	if err := runTerraform(workDir, env, "init", "-input=false"); err != nil {
		return fmt.Errorf("terraform init failed: %w", err)
	}
	boldGreen.Println("  Terraform initialized.")
	fmt.Println()

	// Step 4: Run terraform plan first to show what will change.
	boldWhite.Println("Computing execution plan...")
	if err := runTerraform(workDir, env, "plan", "-input=false"); err != nil {
		return fmt.Errorf("terraform plan failed: %w", err)
	}
	fmt.Println()

	// Step 5: Confirm unless auto-approve.
	if !applyAutoApprove {
		fmt.Println(strings.Repeat("─", 50))
		boldYellow.Print("Do you want to apply these changes? (yes/no): ")
		reader := bufio.NewReader(os.Stdin)
		answer, err := reader.ReadString('\n')
		if err != nil {
			return fmt.Errorf("failed to read input: %w", err)
		}
		answer = strings.TrimSpace(strings.ToLower(answer))
		if answer != "yes" {
			boldYellow.Println("\nApply cancelled.")
			return nil
		}
		fmt.Println()
	}

	// Step 6: Run terraform apply.
	boldWhite.Println("Applying changes...")
	applyArgs := []string{"apply", "-input=false", "-auto-approve"}
	if err := runTerraform(workDir, env, applyArgs...); err != nil {
		boldRed.Println("\nApply failed!")
		return fmt.Errorf("terraform apply failed: %w", err)
	}

	fmt.Println()
	fmt.Println(strings.Repeat("─", 50))
	boldGreen.Printf("Stack '%s' applied successfully to '%s' environment.\n", filepath.Base(stackPath), applyEnv)

	return nil
}
