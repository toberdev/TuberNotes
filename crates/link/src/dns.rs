//! Finding the relay's address by asking the system, as every other part of
//! the app does. iroh would ask name servers of its own choosing, public ones
//! among them, and would learn nothing of a VPN's.

use std::{
    net::{IpAddr, Ipv4Addr, Ipv6Addr},
    pin::Pin,
};

use iroh::dns::{BoxIter, DnsError, DnsResolver, Resolver, TxtRecordData};
use n0_error::AnyError;

#[derive(Debug)]
struct System;

type Found<T> = Pin<Box<dyn Future<Output = Result<BoxIter<T>, DnsError>> + Send + 'static>>;

pub(crate) fn system() -> DnsResolver {
    DnsResolver::custom(System)
}

async fn look<T: Send + 'static>(host: String, only: fn(IpAddr) -> Option<T>) -> Result<BoxIter<T>, DnsError> {
    let found = tokio::net::lookup_host((host, 0)).await.map_err(|e| DnsError::from(AnyError::from_std(e)))?;
    let found: Vec<T> = found.filter_map(|address| only(address.ip())).collect();
    Ok(Box::new(found.into_iter()))
}

impl Resolver for System {
    fn lookup_ipv4(&self, host: String) -> Found<Ipv4Addr> {
        Box::pin(look(host, |ip| if let IpAddr::V4(ip) = ip { Some(ip) } else { None }))
    }

    fn lookup_ipv6(&self, host: String) -> Found<Ipv6Addr> {
        Box::pin(look(host, |ip| if let IpAddr::V6(ip) = ip { Some(ip) } else { None }))
    }

    /// Only iroh's own address lookup asks for these, and it isn't used.
    fn lookup_txt(&self, _: String) -> Found<TxtRecordData> {
        Box::pin(async { Ok(Box::new(std::iter::empty()) as BoxIter<TxtRecordData>) })
    }

    fn clear_cache(&self) {}

    fn reset(&self) -> Box<dyn Resolver> {
        Box::new(System)
    }
}
