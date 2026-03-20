package cmd

import (
	"bufio"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"github.com/spf13/cobra"
)

var destroyEnv string

var destroyCmd = &cobra.Command{
	Use:   "destroy <stack-path>",
	Short: "Destroy all resources in a stack",
	Long: `Destroy all Terraform-managed resources for a TerraForge stack.

This command will permanently destroy all resources managed by the given
stack in the specified environment. It always requires explicit confirmation
by typing the stack name.

WARNING: This action is irreversible. All resources will be permanently deleted.

When --localstack is set, destroys resources in LocalStack only.

Examples:
  # Destroy dev environment resources
  terraforge destroy stacks/my-service --env dev

  # Destroy production (requires typing stack name to confirm)
  terraforge destroy stacks/my-service --env prod

  # Destroy LocalStack resources
  terraforge destroy stacks/my-service --env dev --localstack`,
	Args: cobra.ExactArgs(1),
	RunE: runDestroy,
}

func init() {
	destroyCmd.Flags().StringVarP(&destroyEnv, "env", "e", "dev", "target environment (dev, staging, prod)")
	rootCmd.AddCommand(destroyCmd)
}

func runDestroy(cmd *cobra.Command, args []string) error {
	stackPath := args[0]
	stackName := filepath.Base(stackPath)

	// Validate stack path exists.
	stackFile := filepath.Join(stackPath, "stack.yaml")
	if _, err := os.Stat(stackFile); os.IsNotExist(err) {
		return fmt.Errorf("stack not found: %s", stackFile)
	}

	env := buildEnv()

	boldRed.Printf("DESTROY stack: %s [env=%s]\n", stackPath, destroyEnv)
	fmt.Println(strings.Repeat("─", 50))
	fmt.Println()
	boldRed.Println("WARNING: This will permanently destroy all resources!")
	fmt.Println()

	// Show what will be destroyed.
	workDir := filepath.Join(".terraforge", "workspaces", stackName, destroyEnv)

	// Resolve through engine.
	boldWhite.Println("Resolving stack configuration...")
	resolveArgs := []string{"resolve", stackPath, "--env", destroyEnv}
	if localstack {
		resolveArgs = append(resolveArgs, "--localstack")
	}
	if _, err := runEngineWithEnv(env, resolveArgs...); err != nil {
		boldRed.Println("Resolution failed!")
		return fmt.Errorf("failed to resolve stack: %w", err)
	}

	// Run terraform init.
	if err := runTerraform(workDir, env, "init", "-input=false"); err != nil {
		return fmt.Errorf("terraform init failed: %w", err)
	}

	// Show plan for destroy.
	boldWhite.Println("\nResources to be destroyed:")
	if err := runTerraform(workDir, env, "plan", "-destroy", "-input=false"); err != nil {
		return fmt.Errorf("terraform plan failed: %w", err)
	}

	// Require explicit confirmation.
	fmt.Println()
	fmt.Println(strings.Repeat("─", 50))
	boldRed.Printf("To confirm destruction, type the stack name '%s': ", stackName)
	reader := bufio.NewReader(os.Stdin)
	answer, err := reader.ReadString('\n')
	if err != nil {
		return fmt.Errorf("failed to read input: %w", err)
	}
	answer = strings.TrimSpace(answer)

	if answer != stackName {
		boldYellow.Println("\nDestroy cancelled. Stack name did not match.")
		return nil
	}

	fmt.Println()
	boldRed.Println("Destroying resources...")
	destroyArgs := []string{"destroy", "-input=false", "-auto-approve"}
	if err := runTerraform(workDir, env, destroyArgs...); err != nil {
		boldRed.Println("\nDestroy failed!")
		return fmt.Errorf("terraform destroy failed: %w", err)
	}

	fmt.Println()
	fmt.Println(strings.Repeat("─", 50))
	boldGreen.Printf("Stack '%s' destroyed in '%s' environment.\n", stackName, destroyEnv)

	return nil
}
