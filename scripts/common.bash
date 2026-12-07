cix_parse_args() {
	local paths_json="null"
	local target="."
	local system=""
	local systems_csv=""
	local dry_run="false"

	while [ "$#" -gt 0 ]; do
		case "$1" in
		--paths)
			paths_json="$2"
			shift 2
			;;
		--system)
			[ "${CIX_ALLOW_SYSTEM:-0}" = "1" ] || {
				echo "Unknown option: $1" >&2
				return 1
			}
			system="$2"
			shift 2
			;;
		--systems)
			[ "${CIX_ALLOW_SYSTEMS:-0}" = "1" ] || {
				echo "Unknown option: $1" >&2
				return 1
			}
			systems_csv="$2"
			shift 2
			;;
		--dry-run)
			[ "${CIX_ALLOW_DRY_RUN:-0}" = "1" ] || {
				echo "Unknown option: $1" >&2
				return 1
			}
			dry_run="true"
			shift
			;;
		--)
			shift
			if [ "$#" -gt 0 ]; then
				target="$1"
				shift
			fi
			;;
		-*)
			echo "Unknown option: $1" >&2
			return 1
			;;
		*)
			target="$1"
			shift
			;;
		esac
	done

	export CIX_PATHS_JSON="$paths_json"
	export CIX_TARGET="$target"
	export CIX_SYSTEM="$system"
	export CIX_SYSTEMS_CSV="$systems_csv"
	export CIX_DRY_RUN="$dry_run"
}
