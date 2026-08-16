{ diagnostics }:
let
  d = diagnostics;

  services = d.source.inline {
    name = "config/services.nix";
    language = "nix";
    content = ''
      services.blog = {
        executor = "auto";
        listen = "127.0.0.1:8080";
      };
    '';
  };

  providers = d.source.inline {
    name = "config/providers.nix";
    language = "nix";
    content = ''
      providers.local.enable = true;
      providers.remote.enable = true;
    '';
  };

  deployment = d.source.inline {
    name = "config/deployment.nix";
    language = "nix";
    content = ''
      deployment = {
        region = "moon-1";
        replicas = 3;
        healthCheck = {
          path = "/ready";
          interval = "5s";
        };
      };
    '';
  };

  portConflict = d.error {
    id = "port-conflict";
    code = "showcase::network::port-conflict";
    message = "two services claim TCP port 8080";
    labels = [
      (d.label.primary {
        source = services;
        span = d.span.range {
          start = {
            line = 3;
            column = 12;
          };
          end = {
            line = 3;
            column = 26;
          };
        };
        message = "first claim";
      })
    ];
    notes = [ "The generated listener table requires unique address/port pairs." ];
  };

  blockedDeployment = d.error {
    id = "blocked-deployment";
    code = "showcase::deployment::blocked";
    message = "deployment generation is blocked";
    causes = [ "port-conflict" ];
    labels = [
      (d.label.primary {
        source = deployment;
        span = d.span.range {
          start = {
            line = 1;
            column = 1;
          };
          end = {
            line = 8;
            column = 3;
          };
        };
        message = "this deployment depends on a valid listener plan";
      })
      (d.label.secondary {
        source = deployment;
        span = d.span.range {
          start = {
            line = 4;
            column = 3;
          };
          end = {
            line = 8;
            column = 1;
          };
        };
        message = "the generated health probe is blocked too";
      })
    ];
    help = [ "resolve the listener conflict, then evaluate again" ];
  };

  ambiguousProvider = d.error {
    id = "ambiguous-provider";
    code = "showcase::provider::ambiguous";
    message = "multiple executors match service `blog`";
    labels = [
      (d.label.primary {
        source = services;
        span = d.span.range {
          start = {
            line = 2;
            column = 14;
          };
          end = {
            line = 2;
            column = 20;
          };
        };
        message = "automatic selection is ambiguous";
      })
      (d.label.secondary {
        source = providers;
        span = d.span.range {
          start = {
            line = 1;
            column = 1;
          };
          end = {
            line = 1;
            column = 31;
          };
        };
        message = "candidate `local`";
      })
      (d.label.secondary {
        source = providers;
        span = d.span.range {
          start = {
            line = 2;
            column = 1;
          };
          end = {
            line = 2;
            column = 32;
          };
        };
        message = "candidate `remote`";
      })
    ];
    help = [ "select one executor explicitly" ];
    suggestions = [
      (d.suggestion.make {
        message = ''replace `"auto"` with `"local"`'';
        applicability = "maybe";
        edits = [
          (d.suggestion.edit {
            source = services;
            span = d.span.range {
              start = {
                line = 2;
                column = 14;
              };
              end = {
                line = 2;
                column = 20;
              };
            };
            replacement = ''"local"'';
            expectedHash = services.hash;
          })
        ];
      })
    ];
  };

  deprecatedSetting = d.warning {
    id = "deprecated-setting";
    code = "showcase::deprecated";
    message = "`healthCheck.interval` will be replaced by `period`";
    tags = [ "deprecated" ];
    labels = [
      (d.label.secondary {
        source = deployment;
        span = d.span.range {
          start = {
            line = 6;
            column = 5;
          };
          end = {
            line = 6;
            column = 20;
          };
        };
        message = "deprecated field";
      })
    ];
    help = [ "rename the field before the next release" ];
  };

  portabilityAdvice = d.advice {
    id = "portability-advice";
    code = "showcase::portability";
    message = "consider embedding generated sources in portable reports";
    notes = [ "Location-only reports remain useful when source text is sensitive." ];
  };
in
d.report.make {
  diagnostics = [
    blockedDeployment
    portConflict
    ambiguousProvider
    deprecatedSetting
    portabilityAdvice
  ];
  roots = [
    "blocked-deployment"
    "ambiguous-provider"
    "deprecated-setting"
    "portability-advice"
  ];
}
