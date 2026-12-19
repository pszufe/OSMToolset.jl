# Added by Codex: distinguish wildcard and exact POI matches and verify metadata on nodes, ways, and relations.
@testset "POI selection and adjacent tags" begin
    mktempdir() do dir
        map = joinpath(dir, "points.osm")
        write(map, """
            <?xml version="1.0"?>
            <osm version="0.6">
              <node id="11" lat="10.25" lon="20.5">
                <tag k="name" v="Oak Park"/>
                <tag k="leisure" v="park"/>
                <tag k="surface" v="grass"/>
              </node>
              <node id="12" lat="10.5" lon="20.75">
                <tag k="amenity" v="parking"/>
                <tag k="name" v="Car Park"/>
              </node>
              <node id="13" lat="10.75" lon="21.0"/>
              <way id="21">
                <nd ref="12"/>
                <nd ref="13"/>
                <tag k="amenity" v="cafe"/>
              </way>
              <relation id="31">
                <member type="way" ref="21" role=""/>
                <member type="node" ref="13" role=""/>
                <tag k="type" v="site"/>
                <tag k="leisure" v="garden"/>
              </relation>
            </osm>
            """)
        config = ScrapePOIConfig(
            "leisure" => AttractivenessMetaPOI(:green, 10, 100),
            ("amenity", "cafe") => AttractivenessMetaPOI(:food, 4, 50),
        )
        columns = [:elemtype, :elemid, :nodeid, :lat, :lon, :key, :value, :group, :influence, :range]
        matched = [
            (:node, 11, 11, 10.25, 20.5, "leisure", "park", :green, 10., 100.),
            (:way, 21, 12, 10.5, 20.75, "amenity", "cafe", :food, 4., 50.),
            (:relation, 31, 12, 10.5, 20.75, "leisure", "garden", :green, 10., 100.),
        ]
        adjacent = [
            (:node, 11, 11, 10.25, 20.5, "name", "Oak Park", missing, missing, missing),
            (:node, 11, 11, 10.25, 20.5, "surface", "grass", missing, missing, missing),
            (:relation, 31, 12, 10.5, 20.75, "type", "site", missing, missing, missing),
        ]
        order = [:elemid, :key]
        expected = DataFrame([collect(column) for column in zip(matched...)], columns)
        expected_all = DataFrame([collect(column) for column in zip(vcat(matched, adjacent)...)], columns)
        @test sort(find_poi(map, config), order) == sort(expected, order)
        @test isequal(sort(find_poi(map, config; all_tags=true), order), sort(expected_all, order))
        # Added by Codex: strict validation preserves all tags and coordinates when the way is complete.
        strict_pois = find_poi(map, config; all_tags=true, strict=true)
        @test isequal(sort(strict_pois, order), sort(expected_all, order))
    end
end

# Added by Codex: check comma-separated values, multiple matches per element, and wildcard keys.
@testset "POI configuration with multiple matches" begin
    mktempdir() do dir
        map = joinpath(dir, "museum.osm")
        write(map, """
            <?xml version="1.0"?>
            <osm version="0.6">
              <node id="101" lat="10.25" lon="20.5">
                <tag k="name" v="Museum &amp; Café"/>
                <tag k="tourism" v="museum"/>
                <tag k="cuisine" v="regional"/>
                <tag k="amenity" v="cafe"/>
                <tag k="wheelchair" v="yes"/>
              </node>
              <node id="102" lat="10.5" lon="20.75">
                <tag k="amenity" v="restaurant"/>
                <tag k="takeaway" v="yes"/>
              </node>
              <node id="103" lat="10.75" lon="21">
                <tag k="amenity" v="bench"/>
                <tag k="wheelchair" v="no"/>
              </node>
            </osm>
            """)
        config = ScrapePOIConfig(DataFrame(
            key=["amenity", "tourism"], values=["cafe,restaurant", "museum"],
            group=[:food, :culture], influence=[4., 7.], range=[50., 200.],
        ))
        order = [:elemid, :key]
        columns = [:elemid, :key, :value, :group, :influence, :range]
        matched = [
            (101, "amenity", "cafe", :food, 4., 50.),
            (101, "tourism", "museum", :culture, 7., 200.),
            (102, "amenity", "restaurant", :food, 4., 50.),
        ]
        adjacent = [
            (101, "cuisine", "regional", missing, missing, missing),
            (101, "name", "Museum & Café", missing, missing, missing),
            (101, "wheelchair", "yes", missing, missing, missing),
            (102, "takeaway", "yes", missing, missing, missing),
        ]
        expected_all = sort(vcat(matched, adjacent); by=row -> (row[1], row[2]))
        @test Tuple.(eachrow(sort(find_poi(map, config), order)[!, columns])) == matched
        with_tags = sort(find_poi(map, config; all_tags=true), order)
        @test isequal(Tuple.(eachrow(with_tags[!, columns])), expected_all)

        yes_tags = sort(find_poi(map, ScrapePOIConfig(("*", "yes"))), order)
        @test Tuple.(eachrow(yes_tags[!, [:elemid, :key, :value]])) ==
              [(101, "wheelchair", "yes"), (102, "takeaway", "yes")]
        every_tag = sort(find_poi(map, ScrapePOIConfig("*")), order)
        @test Tuple.(eachrow(every_tag[!, [:elemid, :key, :value]])) ==
              vcat([row[1:3] for row in expected_all], [(103, "amenity", "bench"), (103, "wheelchair", "no")])
    end
end

# Added by Codex: reproduce a missing first way reference and expect the first available node's coordinates.
@testset "POI coordinates from a way with a missing node" begin
    mktempdir() do dir
        map = joinpath(dir, "incomplete_way.osm")
        write(map, """
            <?xml version="1.0"?>
            <osm version="0.6">
              <node id="11" lat="10.25" lon="20.5"/>
              <node id="12" lat="10.75" lon="21"/>
              <way id="21">
                <nd ref="131669066"/>
                <nd ref="11"/>
                <nd ref="12"/>
                <tag k="amenity" v="parking"/>
              </way>
            </osm>
            """)
        expected = DataFrame(
            elemtype=[:way], elemid=[21], nodeid=[11],
            lat=[10.25], lon=[20.5], key=["amenity"], value=["parking"],
        )
        @test find_poi(map, ScrapePOIConfig("amenity")) == expected
        # Added by Codex: strict mode reports the missing first reference by ID.
        @test_throws KeyError(131669066) find_poi(map, ScrapePOIConfig("amenity"); strict=true)
    end
end

# Added by Codex: verify a missing later reference and a way with no available coordinates.
@testset "POI extraction with incomplete way references" begin
    mktempdir() do dir
        map = joinpath(dir, "incomplete_ways.osm")
        write(map, """
            <?xml version="1.0"?>
            <osm version="0.6">
              <node id="11" lat="10.25" lon="20.5"/>
              <node id="12" lat="10.75" lon="21"/>
              <way id="21">
                <nd ref="11"/>
                <nd ref="99"/>
                <nd ref="12"/>
                <tag k="amenity" v="parking"/>
                <tag k="name" v="Park and Ride"/>
              </way>
              <way id="22">
                <nd ref="100"/>
                <nd ref="101"/>
                <tag k="amenity" v="parking"/>
                <tag k="name" v="Missing Parking"/>
              </way>
            </osm>
            """)
        config = ScrapePOIConfig("amenity")
        expected = DataFrame(
            elemtype=[:way, :way], elemid=[21, 21], nodeid=[11, 11],
            lat=[10.25, 10.25], lon=[20.5, 20.5], key=["amenity", "name"],
            value=["parking", "Park and Ride"],
        )
        @test sort(find_poi(map, config; all_tags=true), :key) == expected
        @test_throws KeyError(99) find_poi(map, config; strict=true, all_tags=true)
    end
end

# Added by Codex: check relation coordinates when an extract omits a member and when a relation uses another relation.
@testset "POI coordinates from relation members" begin
    mktempdir() do dir
        map = joinpath(dir, "relations.osm")
        write(map, """
            <?xml version="1.0"?>
            <osm version="0.6">
              <node id="11" lat="10.25" lon="20.5"/>
              <node id="12" lat="10.75" lon="21"/>
              <relation id="21">
                <member type="way" ref="999" role=""/>
                <member type="node" ref="11" role=""/>
                <member type="node" ref="12" role=""/>
                <tag k="type" v="site"/>
                <tag k="amenity" v="shelter"/>
              </relation>
              <relation id="22">
                <member type="relation" ref="21" role=""/>
                <member type="node" ref="12" role=""/>
                <tag k="type" v="site"/>
                <tag k="amenity" v="drinking_water"/>
              </relation>
            </osm>
            """)
        pois = sort(find_poi(map, ScrapePOIConfig("amenity")), :elemid)
        expected = DataFrame(
            elemtype=[:relation, :relation], elemid=[21, 22], nodeid=[11, 11],
            lat=[10.25, 10.25], lon=[20.5, 20.5], key=["amenity", "amenity"],
            value=["shelter", "drinking_water"],
        )
        @test pois == expected
    end
end

# Added by Codex: omit unresolved relations while preserving a relation anchored at a real node at (0, 0).
@testset "POI coordinates require an available relation member" begin
    mktempdir() do dir
        map = joinpath(dir, "incomplete_relations.osm")
        write(map, """
            <?xml version="1.0"?>
            <osm version="0.6">
              <node id="11" lat="0" lon="0"/>
              <relation id="21">
                <member type="node" ref="999" role=""/>
                <tag k="amenity" v="bench"/>
                <tag k="name" v="Missing bench"/>
              </relation>
              <relation id="22">
                <member type="relation" ref="21" role=""/>
                <tag k="amenity" v="drinking_water"/>
              </relation>
              <relation id="23">
                <member type="relation" ref="22" role=""/>
                <member type="node" ref="11" role=""/>
                <tag k="amenity" v="shelter"/>
                <tag k="name" v="Origin shelter"/>
              </relation>
            </osm>
            """)
        config = ScrapePOIConfig("amenity")
        expected = DataFrame(
            elemtype=[:relation, :relation], elemid=[23, 23], nodeid=[11, 11],
            lat=[0., 0.], lon=[0., 0.], key=["amenity", "name"],
            value=["shelter", "Origin shelter"],
        )
        @test find_poi(map, config) == expected[1:1, :]
        @test sort(find_poi(map, config; all_tags=true, strict=true), :key) == expected
    end
end

# Added by Codex: verify that deduplication retains the full strongest row for each node and group.
@testset "Strongest POI per node and group" begin
    rows = DataFrame(nodeid=[11, 11, 11, 12], group=[:park, :food, :park, :park],
                     influence=[3., 4., 10., 6.], range=[25., 50., 100., 75.])
    order = [:nodeid, :group]
    @test sort(clean_pois_by_group(rows), order) == sort(rows[[2, 3, 4], :], order)
end

# Added by Codex: check linear decay and exact aggregate values for coincident POIs from CSV and DataFrame.
@testset "Attractiveness decay and aggregation" begin
    park = AttractivenessMetaPOI(:park, 10, 100)
    @test calculate_attractiveness.(Ref(park), [0, 50, 100, 101]) == [10., 5., 0., 0.]
    pois = DataFrame(lat=fill(10., 3), lon=fill(20., 3), group=[:park, :park, :food],
                     influence=[10., 4., 3.], range=fill(100., 3))
    mktempdir() do dir
        csvfile = joinpath(dir, "pois.csv")
        CSV.write(csvfile, pois)
        for index in (AttractivenessSpatIndex(pois), AttractivenessSpatIndex(csvfile))
            @test attractiveness(index, 10., 20.) == (food=3., park=14.)
            @test attractiveness(index, 10., 20.; aggregator=maximum) == (food=3., park=10.)
        end
    end
end

# Added by Codex: verify nonzero-distance scores and which POIs appear in the explanation.
@testset "Attractiveness explanation lists contributing POIs" begin
    reference = OpenStreetMapX.LLA(0., 0.)
    pois = DataFrame(
        lat=fill(0., 5), lon=fill(0., 5),
        group=[:park, :food, :park, :at_limit, :out_of_range],
        influence=[10., 8., 10., 20., 30.],
        range=[10., 20., 10., 5., 2.],
    )
    index = AttractivenessSpatIndex(pois, reference)
    query = ENU(3., 4.)
    # Every POI is exactly 5 m away. Each park contributes half its influence,
    # and food contributes three quarters. The other groups contribute zero.
    expected_scores = (at_limit=0., food=6., out_of_range=0., park=10.)
    @test attractiveness(index, query) == expected_scores

    explained = attractiveness(index, query; explain=true)
    @test (at_limit=explained.at_limit, food=explained.food,
           out_of_range=explained.out_of_range, park=explained.park) == expected_scores
    expected_rows = DataFrame(
        group=[:food, :park, :park], influence=[8., 10., 10.],
        range=[20., 10., 10.], attractiveness=[6., 5., 5.],
        poidistance=fill(5., 3), lat=fill(0., 3), lon=fill(0., 3),
    )
    @test sort(explained.explanation, :group) == expected_rows

    empty_result = attractiveness(index, ENU(100., 100.); explain=true)
    @test (at_limit=empty_result.at_limit, food=empty_result.food,
           out_of_range=empty_result.out_of_range, park=empty_result.park) ==
          (at_limit=0., food=0., out_of_range=0., park=0.)
    @test isempty(empty_result.explanation)
end

# Added by Codex: verify Euclidean distance, insertion-order independence, and the empty-query result.
@testset "Nearest node ID and distance in metres" begin
    ids = [61, 72]
    points = [ENU(3., 4.), ENU(0., 9.)]
    reference = OpenStreetMapX.LLA(0., 0.)
    for order in ([1, 2], [2, 1])
        index = NodeSpatIndex(ids[order], points[order], reference; node_range=20.)
        @test findnode(index, ENU(0., 0.)) == (distance=5., nodeid=61)
        @test findnode(index, ENU(0., 9.)) == (distance=0., nodeid=72)
        @test findnode(index, ENU(100., 100.)) == (distance=Inf, nodeid=0)
    end
end
