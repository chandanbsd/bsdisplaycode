import Foundation

/// Built-in rule packs for Python web and data frameworks. They are data in the same schema a reader can
/// import: each relation names the dotted callee a call must resolve to, so a project's own function that
/// happens to be called `render` is never mistaken for Django's.
public enum PythonFrameworkPacks {
    public static let all: [FrameworkRulePack] = [django, flask, fastapi, sqlalchemy]

    private static let httpMethods = ["get", "post", "put", "delete", "patch", "head", "options", "trace"]
    private static let templates = ["**/templates/{value}"]

    /// `prefixes` crossed with `names`: `["flask.Flask", "flask.Blueprint"]` and `["route", "get"]`.
    private static func callees(_ prefixes: [String], _ names: [String]) -> [String] {
        prefixes.flatMap { prefix in names.map { "\(prefix).\($0)" } }
    }

    // MARK: Django

    public static let django = FrameworkRulePack(
        id: "python.django",
        displayName: "Django",
        origin: .builtIn,
        license: "Apache-2.0",
        detection: FrameworkDetection(fileNames: ["manage.py"], importNames: ["django"]),
        relations: [
            FrameworkRelationRule(
                id: "django.url-path", description: "Django URL pattern", kind: .route,
                callees: ["django.urls.path", "django.urls.re_path", "django.urls.conf.path", "django.urls.conf.re_path",
                          "django.conf.urls.re_path"],
                argument: FrameworkArgumentSelector(index: 0, label: "route"),
                handlerArgument: FrameworkArgumentSelector(index: 1, label: "view"), stripSuffixes: [".as_view"]
            ),
            FrameworkRelationRule(
                id: "django.url-regex", description: "Django URL pattern (url)", kind: .route,
                callees: ["django.conf.urls.url"],
                argument: FrameworkArgumentSelector(index: 0, label: "regex"),
                handlerArgument: FrameworkArgumentSelector(index: 1, label: "view"), stripSuffixes: [".as_view"]
            ),
            FrameworkRelationRule(
                id: "django.include", description: "Django URL include", kind: .module,
                callees: ["django.urls.include", "django.urls.conf.include", "django.conf.urls.include"],
                argument: FrameworkArgumentSelector(index: 0, label: "arg")
            ),
            FrameworkRelationRule(
                id: "django.reverse", description: "Django URL name", kind: .endpoint,
                callees: ["django.urls.reverse", "django.urls.reverse_lazy", "django.urls.base.reverse", "django.urls.base.reverse_lazy"],
                argument: FrameworkArgumentSelector(index: 0, label: "viewname"), routeLabel: "name"
            ),
            FrameworkRelationRule(
                id: "django.redirect", description: "Django redirect to a URL name", kind: .endpoint,
                callees: ["django.shortcuts.redirect"],
                argument: FrameworkArgumentSelector(index: 0, label: "to"), routeLabel: "name"
            ),
            FrameworkRelationRule(
                id: "django.render", description: "Django template", kind: .resource,
                callees: ["django.shortcuts.render", "django.shortcuts.render_to_response"],
                argument: FrameworkArgumentSelector(index: 1, label: "template_name"), targetPatterns: templates
            ),
            FrameworkRelationRule(
                id: "django.template-loader", description: "Django template", kind: .resource,
                callees: ["django.template.loader.render_to_string", "django.template.loader.get_template",
                          "django.template.loader.select_template"],
                argument: FrameworkArgumentSelector(index: 0, label: "template_name"), targetPatterns: templates
            ),
            FrameworkRelationRule(
                id: "django.template-response", description: "Django template", kind: .resource,
                callees: ["django.template.response.TemplateResponse", "django.template.response.SimpleTemplateResponse"],
                argument: FrameworkArgumentSelector(index: 1, label: "template"), targetPatterns: templates
            ),
            FrameworkRelationRule(
                id: "django.template-view", description: "Django template view", kind: .resource,
                callees: ["django.views.generic.TemplateView.as_view", "django.views.generic.base.TemplateView.as_view"],
                argument: FrameworkArgumentSelector(label: "template_name"), targetPatterns: templates
            ),
            FrameworkRelationRule(
                id: "django.model-reference", description: "Django model relation", kind: .symbol,
                callees: callees(
                    ["django.db.models", "django.db.models.fields.related"],
                    ["ForeignKey", "OneToOneField", "ManyToManyField"]
                ),
                argument: FrameworkArgumentSelector(index: 0, label: "to"), symbolKinds: [.class]
            ),
        ]
    )

    // MARK: Flask

    public static let flask = FrameworkRulePack(
        id: "python.flask",
        displayName: "Flask",
        origin: .builtIn,
        license: "Apache-2.0",
        detection: FrameworkDetection(importNames: ["flask"]),
        relations: [
            FrameworkRelationRule(
                id: "flask.route", description: "Flask route", kind: .route,
                callees: callees(
                    ["flask.Flask", "flask.Blueprint", "flask.sansio.app.App", "flask.sansio.blueprints.Blueprint",
                     "flask.sansio.scaffold.Scaffold"],
                    ["route"] + httpMethods
                ),
                argument: FrameworkArgumentSelector(index: 0, label: "rule")
            ),
            FrameworkRelationRule(
                id: "flask.add-url-rule", description: "Flask route", kind: .route,
                callees: callees(["flask.Flask", "flask.Blueprint", "flask.sansio.app.App", "flask.sansio.blueprints.Blueprint"], ["add_url_rule"]),
                argument: FrameworkArgumentSelector(index: 0, label: "rule"),
                handlerArgument: FrameworkArgumentSelector(index: 2, label: "view_func")
            ),
            FrameworkRelationRule(
                id: "flask.render-template", description: "Flask template", kind: .resource,
                callees: ["flask.render_template", "flask.templating.render_template"],
                argument: FrameworkArgumentSelector(index: 0, label: "template_name_or_list"), targetPatterns: templates
            ),
            FrameworkRelationRule(
                id: "flask.url-for", description: "Flask endpoint", kind: .endpoint,
                callees: ["flask.url_for", "flask.helpers.url_for"],
                argument: FrameworkArgumentSelector(index: 0, label: "endpoint")
            ),
        ]
    )

    // MARK: FastAPI

    public static let fastapi = FrameworkRulePack(
        id: "python.fastapi",
        displayName: "FastAPI",
        origin: .builtIn,
        license: "Apache-2.0",
        detection: FrameworkDetection(importNames: ["fastapi"]),
        relations: [
            FrameworkRelationRule(
                id: "fastapi.route", description: "FastAPI route", kind: .route,
                callees: callees(
                    ["fastapi.FastAPI", "fastapi.APIRouter", "fastapi.applications.FastAPI", "fastapi.routing.APIRouter"],
                    ["api_route"] + httpMethods
                ),
                argument: FrameworkArgumentSelector(index: 0, label: "path")
            ),
            FrameworkRelationRule(
                id: "fastapi.add-route", description: "FastAPI route", kind: .route,
                callees: callees(
                    ["fastapi.FastAPI", "fastapi.APIRouter", "fastapi.applications.FastAPI", "fastapi.routing.APIRouter"],
                    ["add_api_route"]
                ),
                argument: FrameworkArgumentSelector(index: 0, label: "path"),
                handlerArgument: FrameworkArgumentSelector(index: 1, label: "endpoint")
            ),
            FrameworkRelationRule(
                id: "fastapi.template-response", description: "FastAPI template", kind: .resource,
                callees: ["fastapi.templating.Jinja2Templates.TemplateResponse", "starlette.templating.Jinja2Templates.TemplateResponse"],
                argument: FrameworkArgumentSelector(index: 0, label: "name"), targetPatterns: templates
            ),
            FrameworkRelationRule(
                id: "fastapi.template-response-request", description: "FastAPI template", kind: .resource,
                callees: ["fastapi.templating.Jinja2Templates.TemplateResponse", "starlette.templating.Jinja2Templates.TemplateResponse"],
                argument: FrameworkArgumentSelector(index: 1, label: "name"), targetPatterns: templates
            ),
        ]
    )

    // MARK: SQLAlchemy

    public static let sqlalchemy = FrameworkRulePack(
        id: "python.sqlalchemy",
        displayName: "SQLAlchemy",
        origin: .builtIn,
        license: "Apache-2.0",
        detection: FrameworkDetection(importNames: ["sqlalchemy", "flask_sqlalchemy", "sqlmodel"]),
        relations: [
            FrameworkRelationRule(
                id: "sqlalchemy.relationship", description: "SQLAlchemy relationship", kind: .symbol,
                callees: ["sqlalchemy.orm.relationship", "sqlalchemy.orm.relation", "sqlalchemy.orm.relationships.relationship",
                          "flask_sqlalchemy.SQLAlchemy.relationship", "sqlmodel.Relationship"],
                argument: FrameworkArgumentSelector(index: 0, label: "argument"), symbolKinds: [.class]
            ),
            FrameworkRelationRule(
                id: "sqlalchemy.foreign-key", description: "SQLAlchemy foreign key", kind: .table,
                callees: ["sqlalchemy.ForeignKey", "sqlalchemy.schema.ForeignKey", "flask_sqlalchemy.SQLAlchemy.ForeignKey"],
                argument: FrameworkArgumentSelector(index: 0, label: "column")
            ),
        ]
    )
}
