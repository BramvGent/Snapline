import { upload } from "../../../Sources/Snapline/Resources/snapline-upload.ts";

Deno.serve((req) => upload(req, Deno.env.get("SNAPLINE_UPLOAD_HASH") ?? ""));
