source common.sh
python3 generate.py
swiftc "${flags[@]}" -import-objc-header "$src/DynamicIsland-Bridging-Header.h" -D ISLAND_WEATHERKIT -module-name Atoll -parse-as-library -enable-batch-mode -j 5 -driver-batch-count 30 -incremental -output-file-map map.json -c @files.txt -no-color-diagnostics -suppress-warnings
