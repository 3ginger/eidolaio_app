import postgres from "npm:postgres@3.4.7";

const db = postgres(Deno.env.get("SUPABASE_DB_URL")!, { max: 1, prepare: false });
const origin = Deno.env.get("SUPABASE_URL")!;
const base = origin + "/storage/v1";
const token = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const storageHeaders = { apikey: token, Authorization: "Bearer " + token };
const bucket = "eidola-media";

Deno.serve(async req => {
  try {
    const auth = req.headers.get("Authorization") ?? "";
    if (!auth.startsWith("Bearer ") || auth.length > 150) return new Response(null, {status:401});
    const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(auth.slice(7)));
    const hash = Array.from(new Uint8Array(digest), b => b.toString(16).padStart(2,"0")).join("");
    const [client] = await db`SELECT 1 FROM eidola.media_service_credentials WHERE digest = ${hash}`;
    if (!client) return new Response(null,{status:401});
    const id = new URL(req.url).pathname.split("/").pop()!;
    if (!/^[A-Za-z0-9_-]{8,128}$/.test(id)) return new Response(null,{status:400});
    const [asset] = await db`SELECT status,object_path,content_type,bytes FROM eidola.media_assets WHERE key=${id}`;
    if (!asset) return new Response(null,{status:404});
    const path = bucket + "/" + asset.object_path.split("/").map(encodeURIComponent).join("/");
    if (req.method === "PUT" && asset.status === "pending" && asset.object_path === "uploads/"+id) {
      const bytes = await req.arrayBuffer();
      if (bytes.byteLength !== Number(asset.bytes) || bytes.byteLength > 10485760) return new Response(null,{status:400});
      const r = await fetch(base+"/object/"+path,{method:"POST",headers:{...storageHeaders,"Content-Type":asset.content_type},body:bytes});
      return new Response(null,{status:r.ok ? 201 : 502});
    }
    if(req.method==="GET" && new URL(req.url).searchParams.has("review") && asset.status==="pending" && asset.object_path==="uploads/"+id) {
      const result=await fetch(base+"/object/"+path,{headers:storageHeaders});
      if(!result.ok)return new Response(null,{status:result.status===404?404:502});
      return new Response(result.body,{headers:{"Content-Type":asset.content_type,"Cache-Control":"no-store"}});
    }
    if (req.method === "GET" && asset.status === "approved") {
      const r = await fetch(base+"/object/sign/"+path,{method:"POST",headers:{...storageHeaders,"Content-Type":"application/json"},body:JSON.stringify({expiresIn:60})});
      if (!r.ok) return new Response(null,{status:502});
      const {signedURL} = await r.json();
      return Response.json({url:base+signedURL},{headers:{"Cache-Control":"no-store"}});
    }
    if (req.method === "DELETE" && asset.status !== "approved") {
      const r=await fetch(base+"/object/"+path,{method:"DELETE",headers:storageHeaders});
      return new Response(null,{status:r.ok || r.status===404 ? 204 : 502});
    }
    return new Response(null,{status:404});
  } catch {
    return new Response(null,{status:503});
  }
});
