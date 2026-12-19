# Added by Codex: extract top-level OSM elements and IDs from the file being checked.
osm_elements(osm, name) = [element for element in eachelement(osm) if nodename(element) == name]
get_nodeids(osm) = [parse(Int, node["id"]) for node in osm_elements(osm, "node")]
get_nodeids(f::AbstractString) = get_nodeids(root(readxml(f)))

# Added by Codex: verify all six Boston outputs before comparing node coverage.
@testset "Boston tile files preserve the input nodes" begin
    expected_ids = Set(get_nodeids(test_map))
    mktempdir() do dir
        outfiles = tile_osm_file(test_map; nrow=2, ncol=3, out_dir=dir)
        @test size(outfiles) == (2, 3)
        @test length(unique(outfiles)) == 6
        actual_ids = Set{Int}()
        for file in outfiles
            path = joinpath(dir, file)
            @test isfile(path)
            osm = root(readxml(path))
            @test nodename(osm) == "osm"
            union!(actual_ids, get_nodeids(osm))
        end
        @test actual_ids == expected_ids
    end
end

# Added by Codex: check tile placement and references for crossing ways and nested relations.
@testset "Tile placement and crossing way and relation references" begin
    mktempdir() do dir
        map = joinpath(dir, "asymmetric.osm")
        # Added by Codex: use valid XML with single quotes and a uid before the way id.
        write(map, """
            <?xml version="1.0"?>
            <osm version="0.6">
              <bounds minlat="10" minlon="20" maxlat="14" maxlon="32"/>
              <node id="11" lat="11" lon="29"/>
              <node id="12" lat="13" lon="21"/>
              <node lat="11" id='21' lon="23"/>
              <node id="22" lat="11" lon="25"/>
              <way uid="303" id='31'>
                <nd ref='21'/>
                <nd ref="22"/>
                <tag k="highway" v="residential"/>
              </way>
              <relation id='41'>
                <member role="street" ref='31' type='way'/>
                <member type="node" ref="11" role="house"/>
                <tag k="type" v="associatedStreet"/>
              </relation>
              <relation id="42">
                <member type='relation' ref='41' role=""/>
                <member type="node" ref="12" role=""/>
                <tag k="type" v="site"/>
              </relation>
            </osm>
            """)
        out_dir = joinpath(dir, "tiles")
        outfiles = tile_osm_file(map; nrow=2, ncol=3, out_dir=out_dir)
        @test size(outfiles) == (2, 3)
        expected_nodes = [
            (21, 22) (21, 22) (11,)
            (12,)    ()       ()
        ]
        # Added by Codex: enumerate each relation's local members in source order.
        nested_member = (42, (("relation", 41, ""),))
        along_street = ((41, (("way", 31, "street"),)), nested_member)
        at_house = ((41, (("node", 11, "house"),)), nested_member)
        at_site = ((42, (("node", 12, ""),)),)
        expected_relations = [
            along_street  along_street  at_house
            at_site       ()            ()
        ]
        for cell in CartesianIndices(expected_nodes)
            @testset "row $(cell[1]), column $(cell[2])" begin
                osm = root(readxml(joinpath(out_dir, outfiles[cell])))
                @test Tuple(sort(get_nodeids(osm))) == expected_nodes[cell]
                ways = osm_elements(osm, "way")
                if cell[1] == 1 && cell[2] <= 2
                    @test [parse(Int, way["id"]) for way in ways] == [31]
                    @test [[parse(Int, nd["ref"]) for nd in osm_elements(way, "nd")]
                           for way in ways] == [[21, 22]]
                else
                    @test isempty(ways)
                end
                # Added by Codex: verify relation IDs and every member's type, reference, and role.
                relations = sort(osm_elements(osm, "relation"); by=relation -> parse(Int, relation["id"]))
                actual_relations = Tuple(
                    (parse(Int, relation["id"]),
                     Tuple((member["type"], parse(Int, member["ref"]), member["role"])
                           for member in osm_elements(relation, "member")))
                    for relation in relations
                )
                @test actual_relations == expected_relations[cell]
            end
        end
    end
end

# Added by Codex: compare exact and partial tiles against hand-calculated bounds and dimensions.
@testset "Bounds and grid dimensions in degrees" begin
    @test Float64(FloatLon(181)) == -179.0
    @test FloatLon(-179) - FloatLon(179) == 2.0
    mktempdir() do dir
        for (minlon, maxlat, maxlon, grid_minlon, grid_maxlat, grid_maxlon, nrow, ncol) in (
            (20., 14., 32., 20., 14., 32., 2, 3),
            (20., 15., 33., 20., 16., 36., 3, 4),
            (176., 14., -176., 176., 14., -176., 2, 2),
        )
            @testset "longitude $(minlon) to $(maxlon), latitude 10 to $(maxlat)" begin
                map = joinpath(dir, "bounds.osm")
                write(map, """
                    <?xml version="1.0"?>
                    <osm version="0.6">
                      <bounds minlat="10" minlon="$minlon" maxlat="$maxlat" maxlon="$maxlon"/>
                    </osm>
                    """)
                bounds = Bounds(; minlat=10., minlon=FloatLon(minlon),
                                maxlat, maxlon=FloatLon(maxlon))
                @test getbounds(map) == bounds
                expected_bounds = Bounds(; minlat=10., minlon=FloatLon(grid_minlon),
                                         maxlat=grid_maxlat, maxlon=FloatLon(grid_maxlon))
                expected = (; bounds=expected_bounds, nrow, ncol)
                @test calc_tiling(bounds, 2., 4.) == expected
                @test calc_tiling(map, 2., 4.) == expected
            end
        end
    end
end

# Added by Codex: cover exact longitude limits, fractional rounding, and border nodes in generated tiles.
@testset "Antimeridian border cases" begin
    @testset "Exact endpoints and fractional grid" begin
        @test Bounds(; minlon=180., maxlon=-180.).lonwh == 0.
        @test Bounds(; minlon=-180., maxlon=180.).lonwh == 360.

        bounds = Bounds(; minlat=10.25, maxlat=11.75, minlon=179.75, maxlon=-179.75)
        @test bounds.lonwh == 0.5
        expected = Bounds(; minlat=10., maxlat=12., minlon=FloatLon(179.5),
                          maxlon=FloatLon(-179.5), lonwh=1.)
        @test calc_tiling(bounds, 1., 0.5) == (bounds=expected, nrow=2, ncol=2)
    end

    @testset "Nodes at the seam and outer limits" begin
        mktempdir() do dir
            map = joinpath(dir, "antimeridian.osm")
            write(map, """
                <?xml version="1.0"?>
                <osm version="0.6">
                  <bounds minlat="10" minlon="179" maxlat="12" maxlon="-179"/>
                  <node id="11" lat="10" lon="179"/>
                  <node id="12" lat="10.5" lon="180"/>
                  <node id="13" lat="10.5" lon="-180"/>
                  <node id="14" lat="12" lon="-179"/>
                  <node id="15" lat="11.25" lon="179.25"/>
                  <node id="16" lat="11.75" lon="179.75"/>
                  <way id="21">
                    <nd ref="15"/>
                    <nd ref="16"/>
                    <tag k="highway" v="residential"/>
                  </way>
                </osm>
                """)
            out_dir = joinpath(dir, "tiles")
            outfiles = tile_osm_file(map, 1., 1.; out_dir)
            @test size(outfiles) == (2, 2)
            expected_nodes = [
                (11,)    (12, 13)
                (15, 16) (14,)
            ]
            for cell in CartesianIndices(expected_nodes)
                path = joinpath(out_dir, outfiles[cell])
                @test Tuple(sort(get_nodeids(path))) == expected_nodes[cell]
                minlat, maxlat = ((10., 11.), (11., 12.))[cell[1]]
                minlon, maxlon = ((179., 180.), (180., -179.))[cell[2]]
                expected_bounds = Bounds(; minlat, maxlat, minlon=FloatLon(minlon),
                                         maxlon=FloatLon(maxlon), lonwh=1.)
                @test getbounds(path) == expected_bounds
            end
        end
    end
end
