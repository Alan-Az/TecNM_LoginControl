using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using System.Text;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;
using Npgsql;
using TecNM.Api.Data;
using TecNM.Api.Modules.ModuleAccess;

namespace TecNM.Api.Modules.Session;

public sealed class SessionService(TecNMDbContext db, IConfiguration configuration)
{
    public const string CookieName = "tecnm_session";

    public string? FrontendUrl => configuration["Session:FrontendUrl"]?.TrimEnd('/');

    public bool IsConfigured(string provider)
    {
        var section = configuration.GetSection($"Session:{provider}");
        return !string.IsNullOrWhiteSpace(section["ClientId"])
            && !string.IsNullOrWhiteSpace(section["ClientSecret"])
            && (provider != "Microsoft" || Guid.TryParse(section["TenantId"], out _))
            && TrySettings(out _, out _, out _)
            && Uri.TryCreate(FrontendUrl, UriKind.Absolute, out var url)
            && url.Scheme == Uri.UriSchemeHttps && url.AbsolutePath == "/"
            && string.IsNullOrEmpty(url.Query) && string.IsNullOrEmpty(url.Fragment);
    }

    public bool IsTrustedOrigin(string? origin)
    {
        return Uri.TryCreate(FrontendUrl, UriKind.Absolute, out var frontend)
            && Uri.TryCreate(origin, UriKind.Absolute, out var requestOrigin)
            && requestOrigin.AbsolutePath == "/" && string.IsNullOrEmpty(requestOrigin.Query)
            && string.IsNullOrEmpty(requestOrigin.Fragment)
            && string.Equals(frontend.GetLeftPart(UriPartial.Authority), requestOrigin.GetLeftPart(UriPartial.Authority), StringComparison.OrdinalIgnoreCase);
    }

    public async Task<User?> FindAuthorizedUserAsync(string provider, ClaimsPrincipal principal, CancellationToken cancellationToken)
    {
        var email = principal.FindFirst("email")?.Value?.Trim();
        if (string.IsNullOrWhiteSpace(email)) return null;
        var normalizedEmail = email.ToLowerInvariant();
        var parts = normalizedEmail.Split('@');
        if (parts.Length != 2 || string.IsNullOrWhiteSpace(parts[0])) return null;

        return provider switch
        {
            "google" => await FindGoogleUserAsync(principal, normalizedEmail, parts[1], cancellationToken),
            "microsoft" => await FindMicrosoftUserAsync(principal, normalizedEmail, parts[1], cancellationToken),
            _ => null
        };
    }

    private async Task<User?> FindGoogleUserAsync(ClaimsPrincipal principal, string email, string domain, CancellationToken cancellationToken)
    {
        var subject = principal.FindFirst("sub")?.Value;
        if (!IsAllowedGoogleAccount(domain, principal)
            || string.IsNullOrWhiteSpace(subject) || subject.Length > 255) return null;

        try
        {
            await db.Set<User>().Where(user => user.GoogleEmail != null && user.GoogleEmail.ToLower() == email
                && user.GoogleSubject == null)
                .ExecuteUpdateAsync(update => update.SetProperty(user => user.GoogleSubject, subject), cancellationToken);
        }
        catch (PostgresException exception) when (exception.SqlState == PostgresErrorCodes.UniqueViolation) { return null; }

        var users = db.Set<User>().Include(user => user.UserType).AsNoTracking();
        var existing = await users.SingleOrDefaultAsync(user => user.GoogleSubject == subject
            && user.GoogleEmail != null && user.GoogleEmail.ToLower() == email, cancellationToken);
        if (existing is not null) return existing;
        if (await db.Set<User>().AsNoTracking().AnyAsync(user => user.GoogleEmail != null && user.GoogleEmail.ToLower() == email, cancellationToken)
            || await db.Set<User>().AsNoTracking().AnyAsync(user => user.GoogleSubject == subject, cancellationToken)) return null;

        return await CreateUserAsync("google", principal, email, subject, null, null, cancellationToken);
    }

    private static bool IsAllowedGoogleAccount(string domain, ClaimsPrincipal principal) =>
        string.Equals(principal.FindFirst("email_verified")?.Value, "true", StringComparison.OrdinalIgnoreCase)
        && domain == "itsmva.edu.mx"
        && principal.FindFirst("hd")?.Value == "itsmva.edu.mx";

    private async Task<User?> FindMicrosoftUserAsync(ClaimsPrincipal principal, string email, string domain, CancellationToken cancellationToken)
    {
        if (domain != "monclova.tecnm.mx"
            || !Guid.TryParse(principal.FindFirst("tid")?.Value, out var tenant)
            || !Guid.TryParse(configuration["Session:Microsoft:TenantId"], out var allowedTenant)
            || tenant != allowedTenant || !Guid.TryParse(principal.FindFirst("oid")?.Value, out var objectId)) return null;

        try
        {
            await db.Set<User>().Where(user => user.MicrosoftEmail != null && user.MicrosoftEmail.ToLower() == email
                && user.MicrosoftTenantId == null && user.MicrosoftObjectId == null)
                .ExecuteUpdateAsync(update => update.SetProperty(user => user.MicrosoftTenantId, tenant)
                    .SetProperty(user => user.MicrosoftObjectId, objectId), cancellationToken);
        }
        catch (PostgresException exception) when (exception.SqlState == PostgresErrorCodes.UniqueViolation) { return null; }

        var users = db.Set<User>().Include(user => user.UserType).AsNoTracking();
        var existing = await users.SingleOrDefaultAsync(user => user.MicrosoftTenantId == tenant && user.MicrosoftObjectId == objectId
            && user.MicrosoftEmail != null && user.MicrosoftEmail.ToLower() == email, cancellationToken);
        if (existing is not null) return existing;
        if (await db.Set<User>().AsNoTracking().AnyAsync(user => user.MicrosoftEmail != null && user.MicrosoftEmail.ToLower() == email, cancellationToken)
            || await db.Set<User>().AsNoTracking().AnyAsync(user => user.MicrosoftTenantId == tenant && user.MicrosoftObjectId == objectId, cancellationToken)) return null;

        return await CreateUserAsync("microsoft", principal, email, null, tenant, objectId, cancellationToken);
    }

    private async Task<User?> CreateUserAsync(string provider, ClaimsPrincipal principal, string email,
        string? googleSubject, Guid? tenantId, Guid? objectId, CancellationToken cancellationToken)
    {
        var defaultType = await db.Set<UserType>().SingleOrDefaultAsync(type => type.Code == "default", cancellationToken);
        if (defaultType is null) return null;
        var isGoogle = provider == "google";
        var (firstNames, paternalLastName) = DisplayNames(principal, email);
        var user = new User
        {
            Id = Guid.NewGuid(),
            UserTypeId = defaultType.Id,
            UserType = defaultType,
            FirstNames = firstNames,
            PaternalLastName = paternalLastName,
            GoogleEmail = isGoogle ? email : null,
            GoogleSubject = isGoogle ? googleSubject : null,
            MicrosoftEmail = isGoogle ? null : email,
            MicrosoftTenantId = isGoogle ? null : tenantId,
            MicrosoftObjectId = isGoogle ? null : objectId
        };
        db.Add(user);
        try
        {
            await db.SaveChangesAsync(cancellationToken);
            return user;
        }
        catch (DbUpdateException exception) when (exception.InnerException is PostgresException { SqlState: PostgresErrorCodes.UniqueViolation })
        {
            db.Entry(user).State = EntityState.Detached;
            var users = db.Set<User>().Include(item => item.UserType).AsNoTracking();
            return isGoogle
                ? await users.SingleOrDefaultAsync(item => item.GoogleSubject == googleSubject
                    && item.GoogleEmail != null && item.GoogleEmail.ToLower() == email, cancellationToken)
                : await users.SingleOrDefaultAsync(item => item.MicrosoftTenantId == tenantId && item.MicrosoftObjectId == objectId
                    && item.MicrosoftEmail != null && item.MicrosoftEmail.ToLower() == email, cancellationToken);
        }
    }

    private static (string FirstNames, string PaternalLastName) DisplayNames(ClaimsPrincipal principal, string email)
    {
        var given = NormalizeName(principal.FindFirst("given_name")?.Value);
        var family = NormalizeName(principal.FindFirst("family_name")?.Value);
        var full = NormalizeName(principal.FindFirst("name")?.Value);

        if (string.IsNullOrEmpty(given) && !string.IsNullOrEmpty(full))
        {
            var separator = full.IndexOf(' ');
            given = separator < 0 ? full : full[..separator];
            if (string.IsNullOrEmpty(family) && separator >= 0) family = full[(separator + 1)..];
        }
        else if (string.IsNullOrEmpty(family) && full.StartsWith(given + " ", StringComparison.OrdinalIgnoreCase))
        {
            family = full[(given.Length + 1)..];
        }

        if (string.IsNullOrEmpty(given)) (given, family) = NamesFromEmail(email, family);
        if (string.IsNullOrEmpty(family)) family = "Institucional";
        return (Truncate(given, 150), Truncate(family, 100));
    }

    private static (string Given, string Family) NamesFromEmail(string email, string family)
    {
        var at = email.IndexOf('@');
        var local = at < 0 ? email : email[..at];
        var parts = local.Split(['.', '_', '-'], StringSplitOptions.RemoveEmptyEntries);
        var given = parts.Length == 0 ? "Usuario" : Capitalize(parts[0]);
        if (string.IsNullOrEmpty(family) && parts.Length > 1) family = Capitalize(string.Join(' ', parts.Skip(1)));
        return (given, family);
    }

    private static string NormalizeName(string? value) =>
        string.IsNullOrWhiteSpace(value) ? "" : string.Join(' ', value.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));

    private static string Capitalize(string value) =>
        value.Length == 0 ? value : char.ToUpperInvariant(value[0]) + value[1..];

    private static string Truncate(string value, int maxLength) =>
        value.Length <= maxLength ? value : value[..maxLength].TrimEnd();

    public string CreateToken(User user, out DateTimeOffset expiresAt)
    {
        if (!TrySettings(out var key, out var issuer, out var audience)) throw new InvalidOperationException("Configuración de sesión incompleta.");
        var now = DateTimeOffset.FromUnixTimeSeconds(DateTimeOffset.UtcNow.ToUnixTimeSeconds());
        expiresAt = now.AddHours(1);
        var token = new JwtSecurityToken(issuer, audience,
            [new Claim(JwtRegisteredClaimNames.Sub, user.Id.ToString()), new Claim("user_type", user.UserType.Code),
             new Claim(JwtRegisteredClaimNames.Iat, now.ToUnixTimeSeconds().ToString(), ClaimValueTypes.Integer64),
             new Claim(JwtRegisteredClaimNames.Jti, Guid.NewGuid().ToString())],
            now.UtcDateTime, expiresAt.UtcDateTime, new SigningCredentials(key, SecurityAlgorithms.HmacSha256));
        // nbf is omitted to preserve the existing token timing contract.
        token.Payload.Remove(JwtRegisteredClaimNames.Nbf);
        return new JwtSecurityTokenHandler().WriteToken(token);
    }

    public async Task<SessionResponse?> GetSessionAsync(string? token, CancellationToken cancellationToken)
    {
        if (string.IsNullOrWhiteSpace(token) || !TrySettings(out var key, out var issuer, out var audience)) return null;
        try
        {
            var handler = new JwtSecurityTokenHandler { MapInboundClaims = false };
            var principal = handler.ValidateToken(token, new TokenValidationParameters
            {
                ValidateIssuer = true, ValidIssuer = issuer, ValidateAudience = true, ValidAudience = audience,
                ValidateIssuerSigningKey = true, IssuerSigningKey = key, RequireSignedTokens = true,
                ValidAlgorithms = [SecurityAlgorithms.HmacSha256], ValidateLifetime = true, RequireExpirationTime = true,
                ClockSkew = TimeSpan.Zero
            }, out var validatedToken);
            if (!Guid.TryParse(principal.FindFirst("sub")?.Value, out var id)
                || !Guid.TryParse(principal.FindFirst("jti")?.Value, out var sessionId) || sessionId == Guid.Empty
                || await db.Set<RevokedSession>().AsNoTracking().AnyAsync(x => x.Id == sessionId, cancellationToken)) return null;
            var user = await db.Set<User>().Include(item => item.UserType).AsNoTracking().SingleOrDefaultAsync(item => item.Id == id, cancellationToken);
            if (user is null) return null;
            return new SessionResponse(new SessionUser(user.Id, user.FirstNames, user.PaternalLastName, user.MaternalLastName,
                new SessionUserType(user.UserType.Code, user.UserType.Name)), new DateTimeOffset(validatedToken.ValidTo, TimeSpan.Zero), sessionId);
        }
        catch (SecurityTokenException) { return null; }
        catch (ArgumentException) { return null; }
    }

    public async Task RevokeAsync(SessionResponse session, CancellationToken cancellationToken)
    {
        if (!await db.Set<RevokedSession>().AnyAsync(x => x.Id == session.SessionId, cancellationToken))
        {
            db.Add(new RevokedSession { Id = session.SessionId, ExpiresAt = session.ExpiresAt });
            try { await db.SaveChangesAsync(cancellationToken); }
            catch (DbUpdateException e) when (e.InnerException is PostgresException { SqlState: PostgresErrorCodes.UniqueViolation }) { }
        }
    }

    private bool TrySettings(out SymmetricSecurityKey key, out string issuer, out string audience)
    {
        issuer = configuration["Session:Issuer"] ?? "";
        audience = configuration["Session:Audience"] ?? "";
        key = null!;
        try
        {
            var bytes = Convert.FromBase64String(configuration["Session:SigningKey"] ?? "");
            if (bytes.Length < 32 || string.IsNullOrWhiteSpace(issuer) || string.IsNullOrWhiteSpace(audience)) return false;
            key = new SymmetricSecurityKey(bytes);
            return true;
        }
        catch (FormatException) { return false; }
    }
}

public sealed record SessionUserType(string Code, string Name);
public sealed record SessionUser(Guid Id, string FirstNames, string PaternalLastName, string? MaternalLastName, SessionUserType UserType);
public sealed record SessionResponse(SessionUser User, DateTimeOffset ExpiresAt, Guid SessionId);
