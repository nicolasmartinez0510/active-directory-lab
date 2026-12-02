.DEFAULT_GOAL := help

ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
TERRAFORM ?= terraform
COMPOSE ?= docker compose
PWSH ?= pwsh

.PHONY: help setup doctor local-up local-down local-logs local-status local-inspect local-health local-reset local-init local-plan local-apply local-destroy local-outputs fmt validate lint test test-static test-terraform test-powershell test-config test-local-idempotency test-local-drift test-local-lifecycle aws-init aws-plan aws-apply aws-start aws-stop aws-destroy aws-outputs ad-init ad-status ad-validate ad-plan ad-apply ad-users ad-groups ad-ou ad-computers ad-policies ad-audit ad-reset ad-demo test-ad-functional

ADLAB := $(PWSH) -NoProfile -File "$(ROOT)/powershell/cli/Invoke-ADLab.ps1"
PROFILE ?= $(ADLAB_PROFILE)
ADLAB_PROFILE_ARG :=
ifneq ($(strip $(PROFILE)),)
ADLAB_PROFILE_ARG := -Profile $(strip $(PROFILE))
endif

help: ## Muestra los comandos disponibles
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z0-9_-]+:.*## / {printf "  %-26s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

setup: ## Copia ejemplos locales e instala Pester, sin desplegar infraestructura
	@sh "$(ROOT)/scripts/local/setup.sh"

doctor: ## Verifica las herramientas locales
	@sh "$(ROOT)/scripts/local/doctor.sh"

local-up: ## Inicia LocalStack en 127.0.0.1:4566
	@$(COMPOSE) -f "$(ROOT)/docker-compose.yml" up -d --wait --wait-timeout 180

local-down: ## Detiene LocalStack sin borrar el estado de Terraform
	@$(COMPOSE) -f "$(ROOT)/docker-compose.yml" down --remove-orphans

local-logs: ## Muestra las ultimas 200 lineas de LocalStack
	@$(COMPOSE) -f "$(ROOT)/docker-compose.yml" logs --tail=200

local-status: ## Muestra el contenedor, la salud y el estado local
	@sh "$(ROOT)/scripts/local/status.sh"

local-inspect: ## Inventaria los recursos simulados del laboratorio
	@sh "$(ROOT)/scripts/local/inspect.sh"

local-health: ## Comprueba la salud del simulador y la coherencia del laboratorio
	@sh "$(ROOT)/scripts/local/health.sh"

local-reset: ## Recupera el estado local si la simulacion desaparecio; requiere CONFIRM=local-reset
	@CONFIRM="$(CONFIRM)" sh "$(ROOT)/scripts/local/reset.sh"

local-init: ## Inicializa Terraform contra LocalStack
	@sh "$(ROOT)/scripts/local/terraform.sh" init

local-plan: ## Planifica el laboratorio simulado
	@sh "$(ROOT)/scripts/local/terraform.sh" plan

local-apply: ## Aplica el laboratorio solo en LocalStack
	@sh "$(ROOT)/scripts/local/terraform.sh" apply

local-destroy: ## Destruye el laboratorio simulado; requiere CONFIRM=local-destroy
	@sh "$(ROOT)/scripts/local/terraform.sh" destroy

local-outputs: ## Muestra las salidas del estado local
	@sh "$(ROOT)/scripts/local/terraform.sh" output

fmt: ## Formatea los archivos Terraform
	@$(TERRAFORM) fmt -recursive "$(ROOT)/terraform"

validate: ## Valida Compose, limites de seguridad, formato y Terraform
	@sh "$(ROOT)/scripts/local/assert-local-boundary.sh"
	@$(COMPOSE) -f "$(ROOT)/docker-compose.yml" config >/dev/null
	@$(TERRAFORM) fmt -recursive -check "$(ROOT)/terraform"
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/tests" init -backend=false -input=false >/dev/null
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/tests" validate
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/environments/local" init -backend=false -input=false >/dev/null
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/environments/local" validate
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/environments/aws" init -backend=false -input=false >/dev/null
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/environments/aws" validate

lint: validate ## Ejecuta las validaciones estaticas y el analisis sintactico de PowerShell
	@$(PWSH) -NoProfile -File "$(ROOT)/scripts/local/lint-powershell.ps1"

test-config: ## Valida JSON Schema y las reglas del dominio de laboratorio
	@$(PWSH) -NoProfile -File "$(ROOT)/scripts/local/test-config.ps1"

test-static: ## Comprueba el workaround local de DHCP y las guardas de los scripts
	@sh "$(ROOT)/scripts/local/test-static.sh"

test-local-idempotency: ## Aplica dos veces y exige un plan vacio; requiere CONFIRM=local-test
	@CONFIRM="$(CONFIRM)" sh "$(ROOT)/scripts/local/test-idempotency.sh"

test-local-drift: ## Altera una etiqueta de red y comprueba que Terraform la restaura; requiere CONFIRM=local-test
	@CONFIRM="$(CONFIRM)" sh "$(ROOT)/scripts/local/test-drift.sh"

test-local-lifecycle: ## Prueba parada, arranque, reinicio, reemplazo y reconstruccion; requiere CONFIRM=local-lifecycle
	@CONFIRM="$(CONFIRM)" sh "$(ROOT)/scripts/local/test-lifecycle.sh"

test-powershell: ## Ejecuta las pruebas Pester
	@$(PWSH) -NoProfile -Command "Import-Module Pester -RequiredVersion 5.7.1; Invoke-Pester -Path '$(ROOT)/powershell/tests' -CI"

test-terraform: ## Ejecuta fmt, terraform test y, si Docker responde, el apply simulado
	@$(TERRAFORM) fmt -recursive -check "$(ROOT)/terraform"
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/tests" init -backend=false -input=false
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/tests" test
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/environments/local" init -backend=false -input=false
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/environments/local" test
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/environments/aws" init -backend=false -input=false
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/environments/aws" test
	@if docker info >/dev/null 2>&1; then \
		$(MAKE) local-up local-init local-apply; \
		sh "$(ROOT)/scripts/local/assert-deployed-lab.sh"; \
		sh "$(ROOT)/scripts/local/plan-clean.sh"; \
	else \
		echo "Docker no esta disponible. Se omitio el aprovisionamiento contra LocalStack." >&2; \
		exit 1; \
	fi

test: test-static test-terraform test-powershell test-config ## Ejecuta la suite local, sin pruebas destructivas

aws-init: ## Inicializa el entorno AWS despues de confirmar cuenta y region
	@sh "$(ROOT)/scripts/aws/assert-aws-context.sh" aws-init
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/environments/aws" init -input=false

aws-plan: ## Planifica el entorno AWS sin aplicarlo
	@sh "$(ROOT)/scripts/aws/assert-aws-context.sh" aws-plan
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/environments/aws" plan -input=false

aws-apply: ## Aplica el entorno AWS; pide CONFIRM=aws-apply y la confirmacion de Terraform
	@if [ "$(CONFIRM)" != "aws-apply" ]; then \
		echo "Refusing to apply real AWS resources. Re-run with CONFIRM=aws-apply." >&2; \
		exit 1; \
	fi
	@sh "$(ROOT)/scripts/aws/assert-aws-context.sh" aws-apply
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/environments/aws" apply

aws-start: ## Inicia solo las instancias etiquetadas del laboratorio; requiere CONFIRM=aws-start
	@sh "$(ROOT)/scripts/aws/set-instance-state.sh" start

aws-stop: ## Detiene solo las instancias etiquetadas del laboratorio; requiere CONFIRM=aws-stop
	@sh "$(ROOT)/scripts/aws/set-instance-state.sh" stop

aws-destroy: ## Destruye el laboratorio AWS; requiere CONFIRM=aws-destroy y la confirmacion de Terraform
	@if [ "$(CONFIRM)" != "aws-destroy" ]; then \
		echo "Refusing to destroy real AWS resources. Re-run with CONFIRM=aws-destroy." >&2; \
		exit 1; \
	fi
	@sh "$(ROOT)/scripts/aws/assert-aws-context.sh" aws-destroy
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/environments/aws" destroy

aws-outputs: ## Muestra las salidas del estado AWS despues de confirmar la cuenta
	@sh "$(ROOT)/scripts/aws/assert-aws-context.sh" aws-outputs
	@$(TERRAFORM) -chdir="$(ROOT)/terraform/environments/aws" output

ad-init: ## Inicializa el perfil indicado (PROFILE=base por defecto) sin tocar LocalStack
	@$(ADLAB) init $(ADLAB_PROFILE_ARG)

ad-status: ## Muestra el perfil activo, sus rutas y los cambios pendientes
	@$(ADLAB) status $(ADLAB_PROFILE_ARG)

ad-validate: ## Valida el estado deseado del perfil seleccionado
	@$(ADLAB) validate $(ADLAB_PROFILE_ARG)

ad-plan: ## Calcula el plan de reconciliacion del perfil sin modificarlo
	@$(ADLAB) plan $(ADLAB_PROFILE_ARG)

ad-apply: ## Aplica el ultimo plan del perfil; las bajas exigen CONFIRM=ad-apply-destructive
	@CONFIRM="$(CONFIRM)" $(ADLAB) apply $(ADLAB_PROFILE_ARG)

ad-users: ## Lista los usuarios del perfil seleccionado
	@$(ADLAB) users list $(ADLAB_PROFILE_ARG)

ad-groups: ## Lista los grupos del perfil seleccionado
	@$(ADLAB) groups list $(ADLAB_PROFILE_ARG)

ad-ou: ## Muestra el arbol de unidades organizativas del perfil seleccionado
	@$(ADLAB) ou tree $(ADLAB_PROFILE_ARG)

ad-computers: ## Lista los equipos simulados del perfil seleccionado
	@$(ADLAB) computers list $(ADLAB_PROFILE_ARG)

ad-policies: ## Lista las definiciones de politica del perfil seleccionado
	@$(ADLAB) policies list $(ADLAB_PROFILE_ARG)

ad-audit: ## Muestra la auditoria del perfil seleccionado
	@$(ADLAB) audit $(ADLAB_PROFILE_ARG)

ad-reset: ## Vacia solo el perfil seleccionado; requiere CONFIRM=ad-reset
	@CONFIRM="$(CONFIRM)" $(ADLAB) reset $(ADLAB_PROFILE_ARG)

ad-demo: ## Inicializa el perfil demo en var/adlab-demo sin tocar el perfil base
	@$(ADLAB) demo -Profile demo

test-ad-functional: ## Ejecuta las pruebas funcionales del directorio simulado
	@$(PWSH) -NoProfile -Command "Import-Module Pester -RequiredVersion 5.7.1; Invoke-Pester -Path '$(ROOT)/powershell/tests/ADLab.Functional.Tests.ps1' -CI"
