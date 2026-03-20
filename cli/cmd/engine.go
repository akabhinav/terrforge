package cmd

import (
	"fmt"
	"os"
	"os/exec"
	"strings"
)

// runEngine invokes the terraforge-engine Python process with the given arguments.
func runEngine(args ...string) ([]byte, error) {
	return runEngineWithEnv(nil, args...)
}

// runEngineWithEnv invokes the terraforge-engine with extra environment variables.
func runEngineWithEnv(extraEnv []string, args ...string) ([]byte, error) {
	if verbose {
		dimWhite.Fprintf(os.Stderr, "Engine call: terraforge-engine %s\n", strings.Join(args, " "))
	}

	cmd := exec.Command("terraforge-engine", args...)
	cmd.Env = append(os.Environ(), extraEnv...)

	output, err := cmd.CombinedOutput()
	if err != nil {
		return output, fmt.Errorf("engine error: %w\n%s", err, string(output))
	}
	return output, nil
}

// runTerraform invokes terraform with the given arguments and environment.
func runTerraform(workDir string, extraEnv []string, args ...string) error {
	if verbose {
		dimWhite.Fprintf(os.Stderr, "Terraform call: terraform %s\n", strings.Join(args, " "))
	}

	cmd := exec.Command("terraform", args...)
	cmd.Dir = workDir
	cmd.Env = append(os.Environ(), extraEnv...)
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	cmd.Stdin = os.Stdin

	return cmd.Run()
}

// runTerraformOutput invokes terraform and captures stdout.
func runTerraformOutput(workDir string, extraEnv []string, args ...string) ([]byte, error) {
	if verbose {
		dimWhite.Fprintf(os.Stderr, "Terraform call: terraform %s\n", strings.Join(args, " "))
	}

	cmd := exec.Command("terraform", args...)
	cmd.Dir = workDir
	cmd.Env = append(os.Environ(), extraEnv...)

	output, err := cmd.CombinedOutput()
	if err != nil {
		return output, fmt.Errorf("terraform error: %w\n%s", err, string(output))
	}
	return output, nil
}

// buildEnv builds the environment variable slice, including LocalStack vars if needed.
func buildEnv() []string {
	var env []string
	if localstack {
		env = append(env, getLocalStackEnv()...)
	}
	return env
}
