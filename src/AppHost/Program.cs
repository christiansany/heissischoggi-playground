var builder = DistributedApplication.CreateBuilder(args);

builder.AddNitroComposition();

var catalog = builder
    .AddDotnetProject("catalog", "../Catalog/Catalog.csproj")
    .WithHttpEndpoint(port: 5101, name: "http")
    .WithGraphQLHttpEndpoint();

var reviews = builder
    .AddDotnetProject("reviews", "../Reviews/Reviews.csproj")
    .WithHttpEndpoint(port: 5102, name: "http")
    .WithGraphQLHttpEndpoint();

builder
    .AddDotnetProject("gateway", "../Gateway/Gateway.csproj")
    .WithHttpEndpoint(port: 5100, name: "http")
    .WithNitroComposition()
    .WithReference(catalog)
    .WithReference(reviews);

// Run the control alongside the failing case, with its own composition archive.
builder
    .AddDotnetProject("gateway-control", "../Gateway/Gateway.csproj")
    .WithHttpEndpoint(port: 5110, name: "http")
    .WithEnvironment("FusionArchive", "catalog-only.far")
    .WithNitroComposition(outputFileName: "catalog-only.far")
    .WithReference(catalog);

builder.Build().Run();
