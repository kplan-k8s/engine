#! /bin/bash
# Increase version by one tick
# eg. 0.2.43 -> 0.2.44

cmd="${1:-get}"
fname="${2:-kplan.yaml}"

basename="${fname##*/}"
if [ "${basename}" == "kplan.yaml" ]; then
    key="version: "
    quote=""
    shift 2
elif [ "${basename}" == "kcl.mod" ]; then
    key="version = "
    quote='"'
    shift 2
else
    key="${3:-version: }"
    quote="${4:-}"
    shift 4
fi


v="$(grep "^${key}" ${fname} | sed -e "s,${key}${quote}\([0-9\.]*\)${quote}.*,\1,")"

case ${cmd} in
    get) echo "$v" ;;
    set)
        sed -i -e "s,^${key}.*,${key}${quote}${1}${quote}," ${fname}
        ;;
    tick)
        t="${v##*.}"
        t=$(($t +1))
        b="${v%.*}"
        sed -i -e "s,^${key}.*,${key}${quote}${b}.${t}${quote}," ${fname}
        ;;
esac

