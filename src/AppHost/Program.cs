var builder = DistributedApplication.CreateBuilder(args);

builder.AddNitroComposition();

var catalog = builder
    .AddProject<Projects.Catalog>("catalog")
    .WithHttpEndpoint(port: 5101, name: "http")
    .WithGraphQLHttpEndpoint();

var reviews = builder
    .AddProject<Projects.Reviews>("reviews")
    .WithHttpEndpoint(port: 5102, name: "http")
    .WithGraphQLHttpEndpoint();

builder
    .AddProject<Projects.Gateway>("gateway")
    .WithHttpEndpoint(port: 5100, name: "http")
    .WithNitroComposition()
    .WithReference(catalog)
    .WithReference(reviews);

// Run the control alongside the failing case, with its own composition archive.
builder
    .AddProject<Projects.Gateway>("gateway-control")
    .WithHttpEndpoint(port: 5110, name: "http")
    .WithEnvironment("FusionArchive", "catalog-only.far")
    .WithNitroComposition(outputFileName: "catalog-only.far")
    .WithReference(catalog);

builder.Build().Run();
