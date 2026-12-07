package main

// TODO WIP clean this up

import (
	"log"
	"os"

	"code.gitea.io/sdk/gitea"
	"gopkg.in/yaml.v3"
)

type Organization struct {
	Name        string
	Description string
}

type Repository struct {
	Name    string
	Owner   string
	Private bool
	Migrate struct {
		Source string
		Mirror bool
	}
}

type Config struct {
	Organizations []Organization
	Repositories  []Repository
}

func main() {
	data, err := os.ReadFile("./config.yaml")

	if err != nil {
		log.Fatalf("Unable to read config file: %v", err)
	}

	config := Config{}

	err = yaml.Unmarshal([]byte(data), &config)

	if err != nil {
		log.Fatalf("error: %v", err)
	}

	gitea_host := os.Getenv("GITEA_HOST")
	gitea_user := os.Getenv("GITEA_USER")
	gitea_password := os.Getenv("GITEA_PASSWORD")

	options := (gitea.SetBasicAuth(gitea_user, gitea_password))
	client, err := gitea.NewClient(gitea_host, options)

	if err != nil {
		log.Fatal(err)
	}

	for _, org := range config.Organizations {
		_, _, err = client.CreateOrg(gitea.CreateOrgOption{
			Name:        org.Name,
			Description: org.Description,
		})

		if err != nil {
			log.Printf("Create organization %s: %v", org.Name, err)
		}
	}

	for _, repo := range config.Repositories {
		if repo.Migrate.Source != "" {
			// The Job re-runs whenever this ConfigMap changes (e.g. a Go
			// dependency bump), so leave repos that already match the config
			// alone: re-creating ops/homelab cuts Argo CD off from its source
			// and changes the repo ID that Woodpecker links to.
			existing, _, err := client.GetRepo(repo.Owner, repo.Name)
			if err == nil &&
				existing.Mirror == repo.Migrate.Mirror &&
				existing.OriginalURL == repo.Migrate.Source &&
				existing.Private == repo.Private {
				log.Printf("Repo %s/%s already matches the config, skipping", repo.Owner, repo.Name)
				continue
			}

			// Re-migrating over an existing repo is a no-op (MigrateRepo
			// errors out and leaves it as-is), which silently freezes
			// mirror:false repos at whatever was imported once and lets
			// mirror:true repos never pick up a config change. Delete first
			// so each run re-creates the repo to match the current config.
			_, err = client.DeleteRepo(repo.Owner, repo.Name)

			if err != nil {
				log.Printf("Delete %s/%s (ok if it doesn't exist yet): %v", repo.Owner, repo.Name, err)
			}

			_, _, err = client.MigrateRepo(gitea.MigrateRepoOption{
				RepoName:       repo.Name,
				RepoOwner:      repo.Owner,
				CloneAddr:      repo.Migrate.Source,
				Service:        gitea.GitServicePlain,
				Mirror:         repo.Migrate.Mirror,
				Private:        repo.Private,
				MirrorInterval: "10m",
			})

			if err != nil {
				log.Printf("Migrate %s/%s: %v", repo.Owner, repo.Name, err)
			}
		} else {
			_, _, err = client.AdminCreateRepo(repo.Owner, gitea.CreateRepoOption{
				Name: repo.Name,
				// Description: "TODO",
				Private: repo.Private,
			})
		}
	}
}
