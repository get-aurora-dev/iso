set dotenv-filename := "iso.env"
set dotenv-load

export image_name := env("IMAGE_NAME", "aurora")
export env_file := env("ENV_FILE", "iso.env")
DEFAULT_TAG := "testing"
DEFAULT_FLAVOR := "main"
DEFAULT_REGISTRY := "ghcr.io/ublue-os"

titanoboa_root := "subprojects/titanoboa"

[arg("FLAVOR", long="flavor", short="f")]
[arg("TAG", long="tag", short="t")]
[arg("REGISTRY", long="registry")]
[arg("VARIANT", long="variant")]
setup-env $TAG=DEFAULT_TAG $FLAVOR=DEFAULT_FLAVOR $REGISTRY=DEFAULT_REGISTRY $VARIANT="webui":
  #!/usr/bin/env bash
  set -eoux pipefail

  rm -f "${env_file}"

  if [[ "${FLAVOR}" =~ main ]]; then
    IMAGE_NAME="aurora"
  else
    IMAGE_NAME="aurora-${FLAVOR}"
  fi

  echo IMAGE_NAME="${IMAGE_NAME}" >> "${env_file}"
  echo FLAVOR="${FLAVOR}" >> "${env_file}"
  echo TAG="${TAG}" >> "${env_file}"

  # live env image
  IMAGE_REF="${REGISTRY}"/"${IMAGE_NAME}":"${TAG}"
  echo IMAGE_REF="${IMAGE_REF}" >> "${env_file}"

  # for debugging other images
  PAYLOAD_REF="${IMAGE_REF}"
  echo PAYLOAD_REF="${PAYLOAD_REF}" >> "${env_file}"

  ARTIFACT_FORMAT="${IMAGE_NAME}"-"${TAG}"-"$(arch)"
  echo ARTIFACT_FORMAT="${ARTIFACT_FORMAT}" >> "${env_file}"

  KARGS="NONE"
  echo KARGS="${KARGS}" >> "${env_file}"

  CONTAINER_IMAGE_NAME="${IMAGE_NAME}-live:${TAG}"
  echo CONTAINER_IMAGE_NAME="${CONTAINER_IMAGE_NAME}" >> "${env_file}"

  cat "${env_file}"

pull:
  #!/usr/bin/env bash
  set -eoux pipefail

  podman pull ${IMAGE_REF} ${PAYLOAD_REF}

convert-brewfile-flatpak-to-titanoboa: pull
  #!/usr/bin/env bash
  set -eou pipefail

  mkdir -p iso_files

  ROOT="$(podman image mount ${IMAGE_REF})"
  trap 'podman image unmount "${IMAGE_REF}" >/dev/null 2>&1' EXIT

  FLATPAK_BREWFILE="/usr/share/ublue-os/homebrew/system-flatpaks.Brewfile"

  grep -P '(?!#)^flatpak' "${ROOT}/${FLATPAK_BREWFILE}" | sed 's/flatpak //' | tr -d '"' | tee iso_files/flatpaks.list

# Builds the container image that is used as the live environment
build-container: convert-brewfile-flatpak-to-titanoboa
  #!/usr/bin/env bash
  set -eoux pipefail

  # TODO: make something that accepts flags so we skip installing flatpaks, the pull inside the container and don't squash for fast local iteration
  podman build \
    --cap-add sys_admin \
    --security-opt label=disable \
    --build-arg PAYLOAD_IMAGE=${PAYLOAD_REF} \
    --build-arg BASE_IMAGE=${IMAGE_REF} \
    --tag "${CONTAINER_IMAGE_NAME}" \
    --squash \
    -f Containerfile \
    .

# Actually builds the iso file
build-iso:
  #!/usr/bin/env bash
  set -eoux pipefail

  if [[ -z "$(ls -A {{ titanoboa_root }})" ]]; then
    echo "submodules missing, run:"
    echo "git submodule update --init --recursive"
    exit 1
  fi

  TITANOBOA_CTR_IMAGE="${CONTAINER_IMAGE_NAME}" \
    bash -x ./{{ titanoboa_root }}/main.sh

  OUTPUT_PATH="./output/Aurora-Live.iso"
  OUTPUT_DIRECTORY="$(realpath output)"

  # used for CI artifacts
  ISO_FULL_PATH="${OUTPUT_DIRECTORY}/${ARTIFACT_FORMAT}.iso"
  ISO_CHECKSUM_FILE="${ISO_FULL_PATH}-CHECKSUM"

  if [[ -f "${OUTPUT_PATH}" ]]; then
    mv "${OUTPUT_PATH}" "${ISO_FULL_PATH}"
  fi

  echo ISO_FULL_PATH="${ISO_FULL_PATH}" >> "${env_file}"

  (cd "${OUTPUT_DIRECTORY}" && sha256sum "${ARTIFACT_FORMAT}.iso" | tee "${ISO_CHECKSUM_FILE}" )
  echo ISO_CHECKSUM_FILE="${ISO_CHECKSUM_FILE}" >> "${env_file}"

clean:
  #!/usr/bin/env bash
  set -eoux pipefail

  podman image rm -f "localhost/aurora-{nvidia-open,}-live:${tag}" || true

  rm -rfv ./output/*.iso
