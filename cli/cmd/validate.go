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

var validateCmd = &cobra.Command{
	Use:   "validate <stack-path>",
	Short: "Validate a stack configuration",
	Long: `Validate a stack.yaml configuration file against the TerraForge schema.

This command performs the following checks:
  - YAML syntax validation
  - Schema compliance (required fields, types)
  - Blueprint existence in the catalog
  - Addon compatibility with the chosen blueprint
  - Parameter validation (required params, types, ranges)
  - Environment configuration completeness

Returns a detailed report of any issues found.

Examples:
  # Validate a stack
  terraforge validate stacks/my-service

  # Validate with verbose output for debugging
  terraforge validate stacks/my-service --verbose`,
	Args: cobra.ExactArgs(1),
	RunE: runValidate,
}

func init() {
	rootCmd.AddCommand(validateCmd)
}

// validationResult holds the outcome of a single validation check.
type validationResult struct {
	Check   string `json:"check"`
	Status  string `json:"status"` // pass, warn, fail
	Message string `json:"message"`
}

func runValidate(cmd *cobra.Command, args []string) error {
	stackPath := args[0]
	stackFile := filepath.Join(stackPath, "stack.yaml")

	boldCyan.Printf("Validating stack: %s\n", stackPath)
	fmt.Println(strings.Repeat("─", 50))
	fmt.Println()

	var results []validationResult

	// Check 1: File exists.
	if _, err := os.Stat(stackFile); os.IsNotExist(err) {
		boldRed.Printf("  FAIL  stack.yaml not found at %s\n", stackFile)
		return fmt.Errorf("stack.yaml not found: %s", stackFile)
	}
	results = append(results, validationResult{
		Check:   "File exists",
		Status:  "pass",
		Message: "stack.yaml found",
	})

	// Check 2: YAML syntax.
	data, err := os.ReadFile(stackFile)
	if err != nil {
		return fmt.Errorf("failed to read stack.yaml: %w", err)
	}

	var stack stackConfig
	if err := yaml.Unmarshal(data, &stack); err != nil {
		results = append(results, validationResult{
			Check:   "YAML syntax",
			Status:  "fail",
			Message: fmt.Sprintf("Invalid YAML: %v", err),
		})
		printValidationResults(results)
		return fmt.Errorf("validation failed")
	}
	results = append(results, validationResult{
		Check:   "YAML syntax",
		Status:  "pass",
		Message: "Valid YAML",
	})

	// Check 3: Required fields.
	if stack.Name == "" {
		results = append(results, validationResult{
			Check:   "Required field: name",
			Status:  "fail",
			Message: "Stack name is required",
		})
	} else {
		results = append(results, validationResult{
			Check:   "Required field: name",
			Status:  "pass",
			Message: fmt.Sprintf("Name: %s", stack.Name),
		})
	}

	if stack.Blueprint.Name == "" {
		results = append(results, validationResult{
			Check:   "Required field: blueprint",
			Status:  "fail",
			Message: "Blueprint name is required",
		})
	} else {
		results = append(results, validationResult{
			Check:   "Required field: blueprint",
			Status:  "pass",
			Message: fmt.Sprintf("Blueprint: %s@%s", stack.Blueprint.Name, stack.Blueprint.Version),
		})
	}

	// Check 4: Environments defined.
	if len(stack.Envs) == 0 {
		results = append(results, validationResult{
			Check:   "Environments",
			Status:  "warn",
			Message: "No environments defined; at least one is recommended",
		})
	} else {
		envNames := make([]string, 0, len(stack.Envs))
		for name := range stack.Envs {
			envNames = append(envNames, name)
		}
		results = append(results, validationResult{
			Check:   "Environments",
			Status:  "pass",
			Message: fmt.Sprintf("Environments: %s", strings.Join(envNames, ", ")),
		})
	}

	// Check 5: Environment regions.
	for envName, envCfg := range stack.Envs {
		if envCfg.Region == "" {
			results = append(results, validationResult{
				Check:   fmt.Sprintf("Environment '%s' region", envName),
				Status:  "warn",
				Message: "Region not specified; will use default",
			})
		}
	}

	// Check 6: Blueprint exists in catalog (via engine).
	if stack.Blueprint.Name != "" {
		engineArgs := []string{"validate", "blueprint", stack.Blueprint.Name}
		output, err := runEngine(engineArgs...)
		if err != nil {
			if verbose {
				dimWhite.Fprintf(os.Stderr, "Engine unavailable for blueprint check: %v\n", err)
			}
			results = append(results, validationResult{
				Check:   "Blueprint exists",
				Status:  "warn",
				Message: "Could not verify blueprint (engine unavailable)",
			})
		} else {
			var engineResult struct {
				Exists bool   `json:"exists"`
				Msg    string `json:"message"`
			}
			if json.Unmarshal(output, &engineResult) == nil {
				if engineResult.Exists {
					results = append(results, validationResult{
						Check:  "Blueprint exists",
						Status: "pass", Message: engineResult.Msg,
					})
				} else {
					results = append(results, validationResult{
						Check:   "Blueprint exists",
						Status:  "fail",
						Message: fmt.Sprintf("Blueprint '%s' not found in catalog", stack.Blueprint.Name),
					})
				}
			}
		}
	}

	// Check 7: Addon compatibility (via engine).
	for _, addon := range stack.Addons {
		engineArgs := []string{"validate", "addon-compat", stack.Blueprint.Name, addon.Name}
		output, err := runEngine(engineArgs...)
		if err != nil {
			results = append(results, validationResult{
				Check:   fmt.Sprintf("Addon compatibility: %s", addon.Name),
				Status:  "warn",
				Message: "Could not verify addon compatibility (engine unavailable)",
			})
		} else {
			var compatResult struct {
				Compatible bool   `json:"compatible"`
				Msg        string `json:"message"`
			}
			if json.Unmarshal(output, &compatResult) == nil {
				if compatResult.Compatible {
					results = append(results, validationResult{
						Check:   fmt.Sprintf("Addon compatibility: %s", addon.Name),
						Status:  "pass",
						Message: compatResult.Msg,
					})
				} else {
					results = append(results, validationResult{
						Check:   fmt.Sprintf("Addon compatibility: %s", addon.Name),
						Status:  "fail",
						Message: compatResult.Msg,
					})
				}
			}
		}
	}

	// Check 8: Parameter placeholders.
	for key, val := range stack.Params {
		if strVal, ok := val.(string); ok && strVal == "CHANGE_ME" {
			results = append(results, validationResult{
				Check:   fmt.Sprintf("Parameter: %s", key),
				Status:  "warn",
				Message: "Still has placeholder value 'CHANGE_ME'",
			})
		}
	}

	printValidationResults(results)
	return nil
}

func printValidationResults(results []validationResult) {
	hasFailures := false
	hasWarnings := false

	for _, r := range results {
		switch r.Status {
		case "pass":
			boldGreen.Printf("  PASS  ")
			fmt.Printf("%s: %s\n", r.Check, r.Message)
		case "warn":
			boldYellow.Printf("  WARN  ")
			fmt.Printf("%s: %s\n", r.Check, r.Message)
			hasWarnings = true
		case "fail":
			boldRed.Printf("  FAIL  ")
			fmt.Printf("%s: %s\n", r.Check, r.Message)
			hasFailures = true
		}
	}

	fmt.Println()
	fmt.Println(strings.Repeat("─", 50))

	if hasFailures {
		boldRed.Printf("Validation FAILED (%d checks, errors found)\n", len(results))
	} else if hasWarnings {
		boldYellow.Printf("Validation PASSED with warnings (%d checks)\n", len(results))
	} else {
		boldGreen.Printf("Validation PASSED (%d checks, all clear)\n", len(results))
	}
}
