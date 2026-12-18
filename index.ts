import express from "express";
import { google } from "googleapis";
import { Server } from "@modelcontextprotocol/sdk/server/index.js";
import { SSEServerTransport } from "@modelcontextprotocol/sdk/server/sse.js";
import {
  CallToolRequestSchema,
  ListToolsRequestSchema,
} from "@modelcontextprotocol/sdk/types.js";

// Initialize Express App
const app = express();
app.use(express.json());

// Enable CORS middleware for web clients (e.g. Claude Web)
app.use((req, res, next) => {
  console.log(`[REQUEST] ${req.method} ${req.originalUrl} - Headers: ${JSON.stringify(req.headers)}`);
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
  res.setHeader("Access-Control-Allow-Headers", "Content-Type, Authorization, X-API-Key");
  if (req.method === "OPTIONS") {
    res.sendStatus(200);
    return;
  }
  next();
});

// Load Security API Key from Environment
const MCP_API_KEY = process.env.MCP_API_KEY?.trim();

// ---------------------------------------------------------
// Google Search Console API Authentication Setup
// ---------------------------------------------------------
function getGoogleAuth() {
  const clientJson = process.env.GCP_SERVICE_ACCOUNT_KEY_JSON?.trim();
  const clientId = process.env.GSC_CLIENT_ID?.trim();
  const clientSecret = process.env.GSC_CLIENT_SECRET?.trim();
  const refreshToken = process.env.GSC_REFRESH_TOKEN?.trim();

  // 1. Service Account JSON key (most secure for machine-to-machine)
  if (clientJson) {
    try {
      console.log("Initializing Google Auth using Service Account JSON...");
      const credentials = JSON.parse(clientJson);
      return new google.auth.GoogleAuth({
        credentials,
        scopes: ["https://www.googleapis.com/auth/webmasters.readonly"],
      });
    } catch (err: any) {
      console.error("Failed to parse GCP_SERVICE_ACCOUNT_KEY_JSON:", err.message);
    }
  }

  // 2. OAuth2 Client (ideal for user context)
  if (clientId && clientSecret && refreshToken) {
    console.log("Initializing Google Auth using OAuth2 credentials...");
    const oauth2Client = new google.auth.OAuth2(clientId, clientSecret);
    oauth2Client.setCredentials({ refresh_token: refreshToken });
    return oauth2Client;
  }

  // 3. Fallback to Application Default Credentials (ADC) on Google Cloud
  console.log("No specific credentials found in env. Falling back to Application Default Credentials (ADC)...");
  return new google.auth.GoogleAuth({
    scopes: ["https://www.googleapis.com/auth/webmasters.readonly"],
  });
}

const auth = getGoogleAuth();
const searchconsole = google.searchconsole({
  version: "v1",
  auth: auth,
});

// ---------------------------------------------------------
// Helper to create and configure a new MCP Server instance
// ---------------------------------------------------------
function createMcpServer() {
  const server = new Server(
    {
      name: "gsc-mcp-server",
      version: "1.0.0",
    },
    {
      capabilities: {
        tools: {},
      },
    }
  );

  // Define tools list
  server.setRequestHandler(ListToolsRequestSchema, async () => {
    return {
      tools: [
        {
          name: "gsc_list_sites",
          description: "List properties verified in Google Search Console",
          inputSchema: {
            type: "object",
            properties: {}
          }
        },
        {
          name: "gsc_query_analytics",
          description: "Query search traffic performance metrics (clicks, impressions, CTR, position) with dimensions and filters.",
          inputSchema: {
            type: "object",
            properties: {
              siteUrl: {
                type: "string",
                description: "The GSC property URL (e.g., 'https://example.com/' or 'sc-domain:example.com')"
              },
              startDate: {
                type: "string",
                description: "Start date in YYYY-MM-DD format"
              },
              endDate: {
                type: "string",
                description: "End date in YYYY-MM-DD format"
              },
              dimensions: {
                type: "array",
                items: { type: "string" },
                description: "Dimensions to group by (date, query, page, country, device, searchAppearance). Max 3."
              },
              rowLimit: {
                type: "number",
                description: "Max number of rows to return (default 1000, max 25000)"
              },
              startRow: {
                type: "number",
                description: "Zero-based index of the first row to return (for pagination)"
              },
              searchType: {
                type: "string",
                description: "Search type (web, webMultimodal, image, video, news, discover, googleNews)"
              },
              scope: {
                type: "string",
                enum: ["overall", "generativeAi"],
                description: "Optional performance scope. overall (default) includes AI. generativeAi returns AI-only clicks, impressions, and CTR, without position; use web, webMultimodal, or discover, with data from 2026-05-18."
              },
              filters: {
                type: "array",
                description: "Dimension filters. Each filter must contain dimension, operator, and expression.",
                items: {
                  type: "object",
                  properties: {
                    dimension: {
                      type: "string",
                      description: "Dimension to filter (country, device, page, query, searchAppearance)"
                    },
                    operator: {
                      type: "string",
                      description: "Operator (contains, equals, notContains, notEquals)"
                    },
                    expression: {
                      type: "string",
                      description: "Filter expression/match term"
                    }
                  },
                  required: ["dimension", "operator", "expression"]
                }
              }
            },
            required: ["siteUrl", "startDate", "endDate"]
          }
        },
        {
          name: "gsc_inspect_url",
          description: "Inspect the indexing status of a specific URL on a verified property.",
          inputSchema: {
            type: "object",
            properties: {
              siteUrl: {
                type: "string",
                description: "The GSC property URL (e.g., 'https://example.com/' or 'sc-domain:example.com')"
              },
              inspectionUrl: {
                type: "string",
                description: "The absolute URL to inspect (must belong to the property)"
              },
              languageCode: {
                type: "string",
                description: "Optional language code (e.g., en-US)"
              }
            },
            required: ["siteUrl", "inspectionUrl"]
          }
        }
      ]
    };
  });

  // Define tools handler
  server.setRequestHandler(CallToolRequestSchema, async (request) => {
    const { name, arguments: args } = request.params;

    try {
      switch (name) {
        case "gsc_list_sites": {
          console.log("Tool execution: gsc_list_sites");
          const res = await searchconsole.sites.list({});
          return {
            content: [
              {
                type: "text",
                text: JSON.stringify(res.data, null, 2)
              }
            ]
          };
        }

        case "gsc_query_analytics": {
          const { siteUrl, startDate, endDate, dimensions, rowLimit, startRow, searchType, scope, filters } = args as any;
          console.log(`Tool execution: gsc_query_analytics for ${siteUrl}`);

          if (!siteUrl || !startDate || !endDate) {
            return {
              content: [
                {
                  type: "text",
                  text: "Error: siteUrl, startDate, and endDate are required parameters."
                }
              ],
              isError: true
            };
          }

          const scopeError =
            scope !== undefined && scope !== "overall" && scope !== "generativeAi"
              ? "scope must be overall or generativeAi."
              : scope === "generativeAi"
                ? !["web", "webMultimodal", "discover"].includes(searchType ?? "web")
                  ? "generativeAi requires searchType web, webMultimodal, or discover."
                  : [...(dimensions ?? []), ...(filters ?? []).map((f: any) => f.dimension)]
                    .some((dimension) => !["date", "page", "country", "device"].includes(dimension))
                    ? "generativeAi supports only date, page, country, and device dimensions."
                    : startDate < "2026-05-18"
                      ? "generativeAi data is available starting 2026-05-18."
                      : null
                : null;
          if (scopeError) {
            return { content: [{ type: "text", text: `Error: ${scopeError}` }], isError: true };
          }

          const requestBody: any = {
            startDate,
            endDate
          };

          if (dimensions) requestBody.dimensions = dimensions;
          if (rowLimit) requestBody.rowLimit = rowLimit;
          if (startRow) requestBody.startRow = startRow;
          if (searchType || scope === "generativeAi") requestBody.type = searchType ?? "web";
          if (scope !== undefined) requestBody.scope = scope;

          if (filters && filters.length > 0) {
            requestBody.dimensionFilterGroups = [
              {
                groupType: "and",
                filters: filters.map((f: any) => ({
                  dimension: f.dimension,
                  operator: f.operator || "equals",
                  expression: f.expression
                }))
              }
            ];
          }

          const res = await searchconsole.searchanalytics.query({
            siteUrl,
            requestBody
          });

          return {
            content: [
              {
                type: "text",
                text: JSON.stringify(res.data, null, 2)
              }
            ]
          };
        }

        case "gsc_inspect_url": {
          const { siteUrl, inspectionUrl, languageCode } = args as any;
          console.log(`Tool execution: gsc_inspect_url for ${inspectionUrl}`);

          if (!siteUrl || !inspectionUrl) {
            return {
              content: [
                {
                  type: "text",
                  text: "Error: siteUrl and inspectionUrl are required parameters."
                }
              ],
              isError: true
            };
          }

          const requestBody: any = {
            siteUrl,
            inspectionUrl
          };

          if (languageCode) requestBody.languageCode = languageCode;

          const res = await searchconsole.urlInspection.index.inspect({
            requestBody
          });

          return {
            content: [
              {
                type: "text",
                text: JSON.stringify(res.data, null, 2)
              }
            ]
          };
        }

        default:
          return {
            content: [
              {
                type: "text",
                text: `Error: Tool ${name} not found.`
              }
            ],
            isError: true
          };
      }
    } catch (err: any) {
      console.error(`Error executing tool ${name}:`, err);
      return {
        content: [
          {
            type: "text",
            text: `API Error: ${err.message || err}`
          }
        ],
        isError: true
      };
    }
  });

  return server;
}

// ---------------------------------------------------------
// Transport Routes & Connection Management
// ---------------------------------------------------------
interface SessionData {
  transport: SSEServerTransport;
  server: Server;
}

const transports = new Map<string, SessionData>();

// Health Check Endpoint
app.get("/health", (req, res) => {
  res.status(200).json({ status: "healthy", activeSessions: transports.size });
});

// SSE Handshake Endpoint
app.get("/sse", async (req, res) => {
  console.log(`New SSE connection request from ${req.ip}`);

  // Require API Key authentication if MCP_API_KEY is configured
  if (MCP_API_KEY) {
    const providedKey = req.query.apiKey || req.headers["x-api-key"] || req.headers["authorization"];
    if (providedKey !== MCP_API_KEY) {
      console.warn(`Unauthorized SSE connection attempt from ${req.ip}`);
      res.status(401).send("Unauthorized: Invalid API Key");
      return;
    }
  }

  // Create transport. Note that the relative route must match the app.post route below
  const transport = new SSEServerTransport("/messages", res);
  const sessionId = transport.sessionId;
  
  // Create a dedicated server instance for this session connection
  const sessionServer = createMcpServer();
  transports.set(sessionId, { transport, server: sessionServer });

  console.log(`Session established: ${sessionId}`);

  transport.onclose = () => {
    console.log(`Session closed: ${sessionId}`);
    transports.delete(sessionId);
  };

  try {
    await sessionServer.connect(transport);
  } catch (error) {
    console.error(`Failed to connect transport for session ${sessionId}:`, error);
    transports.delete(sessionId);
    if (!res.headersSent) {
      res.status(500).send("Failed to initialize SSE connection");
    }
  }
});

// Message Endpoint
app.post("/messages", async (req, res) => {
  const { sessionId } = req.query;
  if (typeof sessionId !== "string") {
    res.status(400).send("Missing sessionId parameter");
    return;
  }

  const session = transports.get(sessionId);
  if (!session) {
    res.status(404).send(`Session ${sessionId} not found`);
    return;
  }

  try {
    await session.transport.handlePostMessage(req, res, req.body);
  } catch (error) {
    console.error(`Error handling message for session ${sessionId}:`, error);
    if (!res.headersSent) {
      res.status(500).send("Internal server error handling message");
    }
  }
});

// Start Express Server
const PORT = process.env.PORT || 8080;
app.listen(PORT, () => {
  console.log(`Google Search Console MCP Server listening on port ${PORT}`);
});
