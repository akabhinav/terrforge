package cmd

import (
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"text/tabwriter"

	"github.com/spf13/cobra"
	"gopkg.in/yaml.v3"
)

var (
	catalogShowAddons bool
	catalogIsAddon    bool
)

var catalogCmd = &cobra.Command{
	Use:   "catalog",
	Short: "Browse available blueprints and addons",
	Long: `Browse the TerraForge catalog of blueprints and addons.

The catalog contains reusable infrastructure templates (blueprints) and
composable modules (addons) that can be combined to build stacks.

Use 'catalog list' to see what's available, or 'catalog describe' to get
detailed information about a specific blueprint or addon.

Examples:
  # List all blueprints
  terraforge catalog list

  # List all addons
  terraforge catalog list --addons

  # Get details about a blueprint
  terraforge catalog describe web-api

  # Get details about an addon
  terraforge catalog describe monitoring --addon`,
}

var catalogListCmd = &cobra.Command{
	Use:   "list",
	Short: "List available blueprints or addons",
	Long: `List all available blueprints or addons from the TerraForge catalog.

By default, lists blueprints. Use --addons to list addons instead.
The output includes name, version, description, and status for each item.

Examples:
  # List all blueprints
  terraforge catalog list

  # List all addons
  terraforge catalog list --addons`,
	RunE: runCatalogList,
}

var catalogDescribeCmd = &cobra.Command{
	Use:   "describe <name>",
	Short: "Show details for a blueprint or addon",
	Long: `Display detailed information about a specific blueprint or addon.

Shows the full description, available parameters, default values,
compatible addons, supported environments, and version history.

Examples:
  # Describe the web-api blueprint
  terraforge catalog describe web-api

  # Describe the monitoring addon
  terraforge catalog describe monitoring --addon`,
	Args: cobra.ExactArgs(1),
	RunE: runCatalogDescribe,
}

func init() {
	catalogListCmd.Flags().BoolVar(&catalogShowAddons, "addons", false, "list addons instead of blueprints")
	catalogDescribeCmd.Flags().BoolVar(&catalogIsAddon, "addon", false, "describe an addon instead of a blueprint")
	catalogCmd.AddCommand(catalogListCmd)
	catalogCmd.AddCommand(catalogDescribeCmd)
	rootCmd.AddCommand(catalogCmd)
}

// catalogEntry represents a blueprint or addon in the catalog.
type catalogEntry struct {
	Name        string   `yaml:"name" json:"name"`
	Version     string   `yaml:"version" json:"version"`
	Description string   `yaml:"description" json:"description"`
	Status      string   `yaml:"status" json:"status"`
	Author      string   `yaml:"author" json:"author"`
	Tags        []string `yaml:"tags" json:"tags"`
}

// catalogDetail has extended info for describe.
type catalogDetail struct {
	catalogEntry `yaml:",inline"`
	Parameters   []parameterInfo `yaml:"parameters" json:"parameters"`
	Addons       []string        `yaml:"compatible_addons,omitempty" json:"compatible_addons,omitempty"`
	Envs         []string        `yaml:"environments,omitempty" json:"environments,omitempty"`
	Versions     []versionInfo   `yaml:"versions,omitempty" json:"versions,omitempty"`
}

type parameterInfo struct {
	Name        string      `yaml:"name" json:"name"`
	Type        string      `yaml:"type" json:"type"`
	Description string      `yaml:"description" json:"description"`
	Default     interface{} `yaml:"default,omitempty" json:"default,omitempty"`
	Required    bool        `yaml:"required" json:"required"`
}

type versionInfo struct {
	Version string `yaml:"version" json:"version"`
	Date    string `yaml:"date" json:"date"`
	Notes   string `yaml:"notes" json:"notes"`
}

func runCatalogList(cmd *cobra.Command, args []string) error {
	itemType := "blueprints"
	if catalogShowAddons {
		itemType = "addons"
	}

	boldCyan.Printf("Available %s:\n\n", itemType)

	// Try to load from local catalog file first.
	entries, err := loadCatalogFromFile(itemType)
	if err != nil {
		// Fall back to engine.
		engineArgs := []string{"catalog", "list", "--type", itemType}
		output, engineErr := runEngine(engineArgs...)
		if engineErr != nil {
			return fmt.Errorf("could not load catalog: tried local file (%v) and engine (%v)", err, engineErr)
		}
		if jsonErr := json.Unmarshal(output, &entries); jsonErr != nil {
			return fmt.Errorf("could not parse catalog from engine: %w", jsonErr)
		}
	}

	if len(entries) == 0 {
		dimWhite.Printf("No %s found in the catalog.\n", itemType)
		return nil
	}

	// Pretty table output.
	w := tabwriter.NewWriter(os.Stdout, 0, 0, 3, ' ', 0)
	boldWhite.Fprintf(w, "NAME\tVERSION\tSTATUS\tDESCRIPTION\t\n")
	fmt.Fprintf(w, "────\t───────\t──────\t───────────\t\n")

	for _, e := range entries {
		statusColor := dimWhite
		switch e.Status {
		case "stable":
			statusColor = boldGreen
		case "beta":
			statusColor = boldYellow
		case "deprecated":
			statusColor = boldRed
		}
		fmt.Fprintf(w, "%s\t%s\t", e.Name, e.Version)
		statusColor.Fprintf(w, "%s", e.Status)
		fmt.Fprintf(w, "\t%s\t\n", e.Description)
	}
	w.Flush()

	fmt.Printf("\nTotal: %d %s\n", len(entries), itemType)
	dimWhite.Printf("Use 'terraforge catalog describe <name>' for details.\n")

	return nil
}

func runCatalogDescribe(cmd *cobra.Command, args []string) error {
	name := args[0]
	itemType := "blueprint"
	if catalogIsAddon {
		itemType = "addon"
	}

	// Try engine first for full detail.
	engineArgs := []string{"catalog", "describe", name, "--type", itemType}
	output, err := runEngine(engineArgs...)

	var detail catalogDetail
	if err != nil {
		if verbose {
			dimWhite.Fprintf(os.Stderr, "Engine unavailable: %v\n", err)
		}
		// Build a placeholder.
		detail = catalogDetail{
			catalogEntry: catalogEntry{
				Name:        name,
				Description: fmt.Sprintf("Details for %s '%s' are not available (engine offline)", itemType, name),
			},
		}
	} else {
		if jsonErr := json.Unmarshal(output, &detail); jsonErr != nil {
			return fmt.Errorf("could not parse %s details: %w", itemType, jsonErr)
		}
	}

	// Display the detail.
	fmt.Println()
	displayType := strings.ToUpper(itemType[:1]) + itemType[1:]
	boldCyan.Printf("  %s: %s\n", displayType, detail.Name)
	fmt.Println(strings.Repeat("─", 50))
	fmt.Println()

	if detail.Version != "" {
		fmt.Printf("  Version:     %s\n", detail.Version)
	}
	if detail.Status != "" {
		fmt.Printf("  Status:      %s\n", detail.Status)
	}
	if detail.Author != "" {
		fmt.Printf("  Author:      %s\n", detail.Author)
	}
	if detail.Description != "" {
		fmt.Printf("  Description: %s\n", detail.Description)
	}
	if len(detail.Tags) > 0 {
		fmt.Printf("  Tags:        %s\n", strings.Join(detail.Tags, ", "))
	}

	if len(detail.Parameters) > 0 {
		fmt.Println()
		boldWhite.Println("  Parameters:")
		w := tabwriter.NewWriter(os.Stdout, 0, 0, 3, ' ', 0)
		fmt.Fprintf(w, "    NAME\tTYPE\tREQUIRED\tDEFAULT\tDESCRIPTION\t\n")
		fmt.Fprintf(w, "    ────\t────\t────────\t───────\t───────────\t\n")
		for _, p := range detail.Parameters {
			req := "no"
			if p.Required {
				req = "yes"
			}
			def := "-"
			if p.Default != nil {
				def = fmt.Sprintf("%v", p.Default)
			}
			fmt.Fprintf(w, "    %s\t%s\t%s\t%s\t%s\t\n", p.Name, p.Type, req, def, p.Description)
		}
		w.Flush()
	}

	if len(detail.Addons) > 0 {
		fmt.Println()
		boldWhite.Println("  Compatible Addons:")
		for _, a := range detail.Addons {
			fmt.Printf("    - %s\n", a)
		}
	}

	if len(detail.Versions) > 0 {
		fmt.Println()
		boldWhite.Println("  Version History:")
		for _, v := range detail.Versions {
			fmt.Printf("    %s (%s): %s\n", v.Version, v.Date, v.Notes)
		}
	}

	fmt.Println()
	return nil
}

// loadCatalogFromFile attempts to read the catalog from a local YAML file.
func loadCatalogFromFile(itemType string) ([]catalogEntry, error) {
	filename := "catalog/blueprints.yaml"
	if itemType == "addons" {
		filename = "catalog/addons.yaml"
	}

	data, err := os.ReadFile(filename)
	if err != nil {
		return nil, err
	}

	var entries []catalogEntry
	if err := yaml.Unmarshal(data, &entries); err != nil {
		return nil, fmt.Errorf("failed to parse %s: %w", filename, err)
	}

	return entries, nil
}
